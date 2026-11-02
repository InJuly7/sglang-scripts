#!/usr/bin/env python3
"""多 rank prof 合并、轨道重排及首个 GPU kernel 起点检查 / 对齐。

三个功能：
1. 读取用户提供的 prof 目录，递归搜索并合并其中的 prof 文件。
   输入支持 .jsonl、.json、.jsonl.gz、.json.gz；JSONL 可逐行存事件或 trace。
   合并后输出一个 Chrome / Perfetto JSON 文件（.json 或 .trace.json.gz）。
   格式说明：输出包含 traceEvents 数组，是完整 JSON，不是逐行独立对象的 JSONL。
   输入目录只放同一次采集的文件；重复 rank 会报错。
   各 rank 的 PID 和 flow ID 会分别隔离，避免轨道或 CPU→GPU 连线串到其他 rank。

2. 将所有 rank 的显示轨道按类型分组，重排为：
   所有 main thread → 所有 GPU streams → 所有 PyTorch Profiler。
   每类内部按 rank 递增排列，GPU streams 在同 rank 内按编号递增。
   其他 CPU 线程保留在 main thread 后面；计算事件的时间戳、时长不受排序影响。
   默认开启（--sort-tracks type）；--sort-tracks none 可关闭。
   --sort-tracks rank 保留旧的按 rank 分组方式。

3. 默认按各 rank 首个 GPU kernel 对齐起点。
   以最小 rank 的起点为基准，分别将其他 rank 的全部事件整体平移。
   每个 rank 内部的事件时长及 CPU→GPU 间隔保留。
   对齐依据、原始起点及平移量写入 mergeAlignment，便于核查。
   --no-align-first-kernel 可关闭对齐，此时仅统一 baseTimeNanoseconds。

用法：
  # 合并、排序，默认对齐首个 GPU kernel。
  python3 merge_prof.py ./prof --output ./merged.trace.json.gz

  # 合并、排序，保留各 rank 首个 GPU kernel 的起点差异。
  python3 merge_prof.py ./prof --output ./merged.trace.json.gz --no-align-first-kernel

仅使用 Python 标准库；一次处理一个输入 trace；原始文件保留，已有输出不会覆盖。
"""

import argparse
import gzip
import json
import os
from pathlib import Path
import re
import tempfile


SUFFIXES = ('.jsonl.gz', '.json.gz', '.jsonl', '.json')


def open_text(path, mode='rt'):
    if path.name.endswith('.gz'):
        return gzip.open(path, mode, encoding='utf-8', compresslevel=1)
    return path.open(mode, encoding='utf-8')


def documents(path):
    with open_text(path) as stream:
        if path.name.endswith(('.jsonl', '.jsonl.gz')):
            for line_number, line in enumerate(stream, 1):
                if line.strip():
                    try:
                        yield json.loads(line)
                    except json.JSONDecodeError as exc:
                        raise ValueError(f'{path}:{line_number}: {exc}') from exc
        else:
            yield json.load(stream)


def unpack(document):
    if isinstance(document, list):
        return {}, document
    if isinstance(document, dict):
        if 'traceEvents' in document:
            return {k: v for k, v in document.items() if k != 'traceEvents'}, document['traceEvents']
        if 'ph' in document:
            return {}, [document]
    raise ValueError('Expected a traceEvents document, event array, or trace event')


def rank_from(path, metadata):
    rank = metadata.get('distributedInfo', {}).get('rank')
    if rank is not None:
        return int(rank)
    match = re.search(r'(?:^|[-_.])(?:TP|rank)[-_=]?(\d+)(?=[-_.]|$)', path.name, re.I)
    return int(match[1]) if match else None


def key(value):
    # Distinguish integer identifiers from string identifiers.
    return type(value).__name__, json.dumps(value, sort_keys=True)


def discover(directory, output=None):
    return sorted({p.resolve() for p in directory.rglob('*')
                  if p.is_file() and p.name.endswith(SUFFIXES)
                  and not re.search(r'(?:^|[-_])merge_\d', p.name)
                  and (output is None or p.resolve() != output.resolve())})


def inspect_sources(paths):
    sources = []
    seen = set()
    for index, path in enumerate(paths):
        metadata = {}
        # For JSONL event streams this only reads the first nonempty line.
        for document in documents(path):
            metadata, _ = unpack(document)
            break
        rank = rank_from(path, metadata)
        if rank is None:
            rank = index
        if rank in seen:
            raise ValueError(f'Duplicate rank {rank}: {path}; keep only one profiling run in the input directory')
        seen.add(rank)
        sources.append((rank, path, metadata))
    return sorted(sources, key=lambda source: source[0])


def kernel_alignment(sources):
    """Align each rank's first GPU kernel to the lowest rank's first kernel."""
    bases = [metadata.get('baseTimeNanoseconds') for _, _, metadata in sources]
    if any(b is None for b in bases) and any(b is not None for b in bases):
        raise ValueError('Some inputs lack baseTimeNanoseconds')
    base = min(bases) if bases[0] is not None else None
    anchors = {}
    for rank, path, metadata in sources:
        first = None
        for document in documents(path):
            _, events = unpack(document)
            for event in events:
                if event.get('cat') == 'kernel' and event.get('ph') == 'X':
                    if first is None or event['ts'] < first['ts']:
                        first = event
        if first is None:
            raise ValueError(f'{path}: no GPU kernel found')
        base_offset = (metadata['baseTimeNanoseconds'] - base) / 1000 if base is not None else 0
        anchors[rank] = {'name': first['name'], 'timestamp_us': first['ts'] + base_offset}
    if len({anchor['name'] for anchor in anchors.values()}) != 1:
        raise ValueError('First GPU kernel names differ across ranks; check that inputs represent the same profiling workload')
    reference_rank = min(anchors)
    reference_timestamp = anchors[reference_rank]['timestamp_us']
    offsets = {}
    for rank, anchor in sorted(anchors.items()):
        shift = reference_timestamp - anchor['timestamp_us']
        offsets[rank] = shift
        print(f'Alignment rank {rank}: shift {shift:+.6f} us', flush=True)
    return offsets, {'method': 'first_gpu_kernel', 'reference_rank': reference_rank,
                     'anchors': anchors, 'offsets_us': offsets,
                     'assumption': 'First GPU kernels represent the same logical point; this is not measured clock synchronization.'}


def track_layout(path, rank, rank_index, group_by='type'):
    """Build display metadata without changing event timestamps or identities."""
    processes, threads = {}, {}
    cpu_categories = {'cpu_op', 'python_function', 'cuda_runtime', 'hip_runtime', 'user_annotation'}
    gpu_categories = {'kernel', 'gpu_memcpy', 'gpu_memset', 'gpu_user_annotation'}
    for document in documents(path):
        _, events = unpack(document)
        for event in events:
            if 'pid' not in event:
                continue
            pk = key(event['pid'])
            process = processes.setdefault(pk, {'value': event['pid'], 'name': '', 'labels': '', 'cats': set(), 'active': False})
            category = event.get('cat')
            if event.get('ph') != 'M':
                process['cats'].add(category)
                process['active'] = True
            if event.get('name') == 'process_name' and event.get('ph') == 'M':
                process['name'] = event.get('args', {}).get('name', '')
            if event.get('name') == 'process_labels' and event.get('ph') == 'M':
                process['labels'] = event.get('args', {}).get('labels', '')
            if 'tid' not in event:
                continue
            if event.get('ph') == 'M' and event.get('name') not in ('thread_name', 'thread_sort_index'):
                continue
            tk = key(event['tid'])
            thread = threads.setdefault((pk, tk), {'value': event['tid'], 'name': '', 'cpu_events': 0})
            if event.get('ph') == 'M' and event.get('name') == 'thread_name':
                thread['name'] = event.get('args', {}).get('name', '')
            if category in cpu_categories and event.get('ph') == 'X':
                thread['cpu_events'] += 1

    def natural(value):
        match = re.search(r'\d+', str(value))
        return (0, int(match[0])) if match else (1, str(value))

    def role(process):
        if process['cats'] & gpu_categories or process['labels'].upper().startswith('GPU'):
            return 1
        if process['cats'] & cpu_categories or process['labels'].upper() == 'CPU':
            return 0
        if 'Trace' in process['cats'] or str(process['value']) in ('Spans', 'Traces'):
            return 2
        return 3

    ordered = sorted(processes, key=lambda pk: (role(processes[pk]), not processes[pk]['active'], natural(processes[pk]['value'])))
    definitions = {}
    for position, pk in enumerate(ordered):
        process = processes[pk]
        category = role(process)
        label = ('CPU', process['labels'] or f'GPU {process["value"]}',
                 'PyTorch Profiler' if str(process['value']) != 'Traces' else 'PyTorch Profiler markers',
                 process['name'] or f'pid {process["value"]}')[category]
        definitions[(pk, None, 'process_name')] = {'name': f'rank {rank:02d} | {label}'}
        # Type is the primary key: every CPU rank precedes every GPU rank,
        # and every GPU rank precedes every profiler rank.
        sort_index = rank_index * 100_000 + position
        if group_by == 'type':
            sort_index += category * 10_000_000
        definitions[(pk, None, 'process_sort_index')] = {'sort_index': sort_index}
        members = [tk for candidate, tk in threads if candidate == pk]
        main = pk if pk in members else (max(members, key=lambda tk: threads[(pk, tk)]['cpu_events']) if members and category == 0 else None)
        members.sort(key=lambda tk: (category == 0 and tk != main, natural(threads[(pk, tk)]['value'])))
        for order, tk in enumerate(members):
            thread = threads[(pk, tk)]
            name = thread['name'] or str(thread['value'])
            if category == 0 and tk == main:
                name = f'main thread | {name}'
            elif category == 1:
                name = name if name.strip().lower().startswith('stream') else f'stream {thread["value"]}'
            elif category == 2 and str(process['value']) == 'Spans':
                name = 'PyTorch Profiler'
            definitions[(pk, tk, 'thread_name')] = {'name': name.strip()}
            definitions[(pk, tk, 'thread_sort_index')] = {'sort_index': order}
    return definitions, threads


def merge(sources, output, time_offsets=None, alignment=None, sort_tracks='type'):
    bases = [metadata.get('baseTimeNanoseconds') for _, _, metadata in sources]
    if any(base is not None for base in bases) and any(base is None for base in bases):
        raise ValueError('Some inputs lack baseTimeNanoseconds; cannot determine a shared time origin')
    base = min(bases) if bases[0] is not None else None
    header = {k: v for k, v in sources[0][2].items()
              if k not in ('traceName', 'trace_id', 'distributedInfo', 'stackFrames', 'baseTimeNanoseconds')}
    if base is not None:
        header['baseTimeNanoseconds'] = base
    header['displayTimeUnit'] = header.get('displayTimeUnit', 'ms')
    header['traceName'] = output.name
    header['mergedRanks'] = [s[0] for s in sources]
    if alignment is not None:
        header['mergeAlignment'] = alignment
    if sort_tracks != 'none':
        header['mergeTrackOrder'] = {'group_by': sort_tracks, 'order': ['main thread', 'stream', 'PyTorch Profiler'], 'other_threads': 'after main thread within CPU process'}
    counts = {}
    next_pid, next_id = 1, 1
    all_frames = {}
    output.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f'.{output.stem}.', suffix='.gz' if output.suffix == '.gz' else '.json', dir=output.parent)
    os.close(fd)
    try:
        with open_text(Path(temporary), 'wt') as stream:
            stream.write('{"traceEvents":[')
            first = True

            def emit(event):
                nonlocal first
                if not first:
                    stream.write(',\n')
                stream.write(json.dumps(event, ensure_ascii=False, separators=(',', ':')))
                first = False

            for rank_index, (rank, path, metadata) in enumerate(sources):
                pids, ids, named = {}, {}, set()
                layout, layout_threads = track_layout(path, rank, rank_index, sort_tracks) if sort_tracks != 'none' else ({}, {})
                emitted_layout = set()
                count = 0
                offset = (metadata['baseTimeNanoseconds'] - base) / 1000 if base is not None else 0
                offset += (time_offsets or {}).get(rank, 0)
                for document in documents(path):
                    current_metadata, events = unpack(document)
                    if current_metadata.get('baseTimeNanoseconds', metadata.get('baseTimeNanoseconds')) != metadata.get('baseTimeNanoseconds'):
                        raise ValueError(f'{path}: time base changed within JSONL')
                    for frame_id, frame in current_metadata.get('stackFrames', {}).items():
                        frame = dict(frame)
                        if 'parent' in frame:
                            frame['parent'] = f'{rank}:{frame["parent"]}'
                        all_frames[f'{rank}:{frame_id}'] = frame
                    for original in events:
                        if not isinstance(original, dict) or 'ph' not in original:
                            raise ValueError(f'{path}: invalid trace event')
                        event = dict(original)
                        if 'pid' in event:
                            original_pid = key(event['pid'])
                            if original_pid not in pids:
                                pids[original_pid] = next_pid
                                next_pid += 1
                            event['pid'] = pids[original_pid]
                        if 'ts' in event and offset:
                            event['ts'] += offset
                        for field in ('id', 'bind_id'):
                            if field in event:
                                identifier = key(event[field])
                                if identifier not in ids:
                                    ids[identifier] = next_id
                                    next_id += 1
                                event[field] = ids[identifier]
                        if 'id2' in event:
                            event['id2'] = dict(event['id2'])
                            for scope, value in event['id2'].items():
                                identifier = key(value)
                                if identifier not in ids:
                                    ids[identifier] = next_id
                                    next_id += 1
                                event['id2'][scope] = hex(ids[identifier])
                        for field in ('sf', 'esf'):
                            if field in event:
                                event[field] = f'{rank}:{event[field]}'
                        layout_key = (original_pid, None if event.get('name', '').startswith('process_') else key(event.get('tid')), event.get('name')) if 'pid' in event else None
                        if event['ph'] == 'M' and layout_key in layout:
                            event['args'] = layout[layout_key]
                            emitted_layout.add(layout_key)
                        elif event['ph'] == 'M' and event.get('name') == 'process_name':
                            event['args'] = dict(event.get('args', {}))
                            event['args']['name'] = f'rank {rank} | {event["args"].get("name", "")}'
                        if event['ph'] == 'M' and event.get('name') == 'process_name':
                            named.add(event['pid'])
                        if sort_tracks == 'none' and event['ph'] == 'M' and event.get('name') == 'process_sort_index':
                            event['args'] = {'sort_index': event['pid']}
                        emit(event)
                        count += 1
                for (pk, tk, name), args in layout.items():
                    if (pk, tk, name) not in emitted_layout:
                        emit({'ph': 'M', 'name': name, 'pid': pids[pk],
                              'tid': layout_threads[(pk, tk)]['value'] if tk is not None else 0, 'args': args})
                        if name == 'process_name':
                            named.add(pids[pk])
                for old_pid, pid in pids.items():
                    if pid not in named:
                        emit({'ph': 'M', 'name': 'process_name', 'pid': pid, 'tid': 0,
                              'args': {'name': f'rank {rank} | pid {json.loads(old_pid[1])}'}})
                counts[rank] = count
                print(f'rank {rank:2d}: {count:,} events <- {path.name}', flush=True)
            stream.write(']')
            header['mergeSources'] = [{'rank': rank, 'file': str(path.resolve()), 'events': counts[rank], 'metadata': metadata}
                                      for rank, path, metadata in sources]
            if all_frames:
                header['stackFrames'] = all_frames
            for field, value in header.items():
                stream.write(',' + json.dumps(field) + ':' + json.dumps(value, ensure_ascii=False, separators=(',', ':')))
            stream.write('}\n')
        # Never overwrite an input or an existing output, even after a long merge.
        os.link(temporary, output)
    finally:
        Path(temporary).unlink(missing_ok=True)
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('directory', type=Path, help='Directory to search recursively')
    parser.add_argument('-o', '--output', type=Path, required=True, help='Output .json or .json.gz file path')
    parser.add_argument('--align-first-kernel', action=argparse.BooleanOptionalAction, default=True, help='Align each rank first GPU kernel to the lowest rank first GPU kernel (default: enabled)')
    parser.add_argument('--sort-tracks', choices=('type', 'rank', 'none'), default='type', help='Group all main threads, then all GPU streams, then all PyTorch Profiler tracks; sort ranks within each type (default: type)')
    args = parser.parse_args()
    try:
        if not args.directory.is_dir():
            raise ValueError(f'Not a directory: {args.directory}')
        paths = discover(args.directory, args.output)
        if not paths:
            raise ValueError('No matching JSON/JSONL profile files found')
        sources = inspect_sources(paths)
        output = args.output
        if not output.name.endswith(('.json', '.json.gz')):
            raise ValueError('Output must end in .json or .json.gz')
        if output.exists():
            raise ValueError(f'Output already exists: {output}')
        offsets, alignment = kernel_alignment(sources) if args.align_first_kernel else (None, None)
        counts = merge(sources, output, offsets, alignment, args.sort_tracks)
        print(f'Merged {len(sources)} ranks, {sum(counts.values()):,} source events -> {output.resolve()} ({output.stat().st_size:,} bytes)')
    except (ValueError, OSError, TypeError, KeyError) as exc:
        parser.exit(1, f'Error: {exc}\n')


if __name__ == '__main__':
    main()
