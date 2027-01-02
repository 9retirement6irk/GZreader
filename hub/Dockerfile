# Python standard library, plus Poppler for the first page of PDF books.
FROM python:3.13-alpine

# The system's packages brought up to date (OpenSSL, zlib…: a scan of the image
# flagged ones the base image hadn't caught up with yet), and pip taken out. The
# hub installs nothing, and pip carries its own copies of urllib3, msgpack and
# setuptools' pkg_resources, which image scanners flag in their turn.
RUN set -eux; \
    apk upgrade --no-cache; \
    apk add --no-cache poppler-utils; \
    pdfinfo -v && pdftoppm -v; \
    site="$(python3 -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"; \
    stdlib="$(python3 -c 'import sysconfig; print(sysconfig.get_paths()["stdlib"])')"; \
    rm -rf "$site"/pip "$site"/pip-* "$site"/setuptools "$site"/setuptools-* "$site"/pkg_resources \
           "$site"/_distutils_hack "$site"/distutils-precedence.pth "$site"/wheel "$site"/wheel-* \
           "$stdlib"/ensurepip /usr/local/bin/pip /usr/local/bin/pip3*; \
    ! python3 -c 'import pip' 2>/dev/null; \
    ! python3 -c 'import setuptools' 2>/dev/null; \
    python3 -c 'import ssl, sqlite3, hashlib, http.server, urllib.request'; \
    adduser -D -H -u 10001 gzhub && mkdir /data && chown gzhub /data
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
