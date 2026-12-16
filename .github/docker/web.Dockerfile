# 由 .github/workflows/images.yml 使用：上下文 = dist/<web>（预构建 html + nginx.conf）
FROM nginx:1.25-alpine
COPY html /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf
EXPOSE 80
