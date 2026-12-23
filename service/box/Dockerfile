# The closed box every fix happens in. Official images only, so there is no apt step to go stale.
# box.js builds it by itself and tags it with a hash of this folder.
FROM golang:1.27-bookworm AS go
FROM python:3.11-slim-bookworm AS py311
FROM python:3.13-slim-bookworm AS py313
FROM node:22-bookworm
COPY --from=go /usr/local/go /usr/local/go
# Two Pythons: 3.11, which most projects still install on, and a newer one for those that ask for it.
COPY --from=py311 /usr/local /opt/py311
COPY --from=py313 /usr/local /opt/py313
# "ca" is an extra root certificate for building behind a company proxy. It does not stay in the image.
RUN --mount=type=secret,id=ca set -e; \
    if [ -s /run/secrets/ca ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/ca PIP_CERT=/run/secrets/ca; fi; \
    printf '/opt/py311/lib\n/opt/py313/lib\n' > /etc/ld.so.conf.d/py.conf; ldconfig; \
    npm install -g --no-audit --no-fund @vscode/ripgrep@1.18.0; \
    ln -s "$(find /usr/local/lib/node_modules/@vscode -name rg -type f | head -1)" /usr/local/bin/rg; \
    /opt/py313/bin/python3.13 -m pip install --no-cache-dir --root-user-action ignore uv==0.14.0 setuptools==80.9.0 wheel; \
    rm -rf /root/.npm /root/.cache /usr/local/go/test; \
    find / -xdev -perm /6000 -type f -exec chmod a-s {} +; \
    useradd -u 10001 -d /home/box -M -s /bin/bash box; mkdir -p /work /home/box /out
COPY tools.mjs relay.mjs probe.py /opt/box/
ENV PATH=/home/box/bin:/home/box/venv/bin:/home/box/go/bin:/usr/local/go/bin:/opt/py311/bin:/opt/py313/bin:/usr/local/bin:/usr/bin:/bin
USER 10001:10001
WORKDIR /work
