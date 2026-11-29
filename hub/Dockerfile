# GZreader's device hub. Standard library only: nothing to install.
FROM python:3.13-alpine

RUN adduser -D -H -u 10001 gzhub && mkdir /data && chown gzhub /data
COPY gzhub /app/gzhub
WORKDIR /app
USER gzhub

ENV HUB_DATA=/data HUB_PORT=8377 PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
VOLUME /data
EXPOSE 8377
HEALTHCHECK --interval=1m --timeout=5s CMD wget -q -O /dev/null http://127.0.0.1:8377/healthz || exit 1

CMD ["python3", "-m", "gzhub"]
