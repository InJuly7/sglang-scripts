export NO_PROXY="${NO_PROXY:+${NO_PROXY},}10.41.103.19"
export no_proxy="${no_proxy:+${no_proxy},}10.41.103.19"

curl http://10.41.103.19:30080/v1/chat/completions \
    -H 'Content-Type: application/json' \
    -d '{
      "model": "/model/glm5.3-flash/iter_0033200_fixclamp_HF_int8",
      "messages": [
        {"role": "user", "content": "你好，请用中文介绍一下快速排序算法"}
      ],
      "temperature": 1,
      "top_p": 0.95,
      "max_tokens": 1024,
      "chat_template_kwargs": {
        "enable_thinking": true
      }
    }'
