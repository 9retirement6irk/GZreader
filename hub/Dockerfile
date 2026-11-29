# GZreader's device hub. Standard library only: nothing to install.
FROM python:3.13-alpine

RUN adduser -D -H -u 10001 gzhub && mkdir /data && chown gzhub /data
COPY gzhub /app/gzhub
WORKDIR /app
USER gzhub

# (which build this is, for a test image: shown at start and at the foot of the portal's pages)
ARG HUB_BUILD=
ENV HUB_DATA=/data HUB_PORT=8377 PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 HUB_BUILD=$HUB_BUILD
VOLUME /data
EXPOSE 8377
HEALTHCHECK --interval=1m --timeout=5s CMD wget -q -O /dev/null http://127.0.0.1:8377/healthz || exit 1

CMD ["python3", "-m", "gzhub"]
