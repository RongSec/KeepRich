# 由 .github/workflows/images.yml 使用：上下文 = dist/backend（预编译 server + config）
FROM alpine:3.19
WORKDIR /app
RUN apk add --no-cache ca-certificates tzdata && adduser -D -H -u 10001 app
ENV TZ=Asia/Shanghai
COPY server /app/server
COPY config /app/config
USER app
EXPOSE 8080
ENTRYPOINT ["/app/server"]
