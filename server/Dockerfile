FROM python:3.13-slim AS native
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev && rm -rf /var/lib/apt/lists/*
COPY native /native
RUN sh /native/build.sh /out

FROM python:3.13-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1 EYEPATCH_DATA=/data
# pactl and parec reach the computer's own sound server, PulseAudio or PipeWire, through its socket.
RUN apt-get update && apt-get install -y --no-install-recommends pulseaudio-utils && rm -rf /var/lib/apt/lists/* \
 && useradd --uid 1000 --create-home eyepatch && mkdir -p /data && chown eyepatch /data
WORKDIR /src
# What it depends on, in a layer of its own: changing the code doesn't download it all again.
COPY pyproject.toml ./
RUN python -c "import tomllib;p=tomllib.load(open('pyproject.toml','rb'))['project'];print('\n'.join(p['dependencies']+p['optional-dependencies']['test']))" > /tmp/needs.txt \
 && pip install -r /tmp/needs.txt && rm /tmp/needs.txt
COPY LICENSE ./
COPY eyepatch ./eyepatch
COPY --from=native /out ./eyepatch/lib
COPY backdrops ./backdrops
COPY site ./site
COPY tests ./tests
RUN pip install --no-deps -e .
USER eyepatch
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD python -c "import os,urllib.request as u;h=os.environ.get('EYEPATCH_HOST','');u.urlopen('http://%s:%s/api/v1/health' % ('127.0.0.1' if h in ('','0.0.0.0') else h, os.environ.get('EYEPATCH_PORT','8970')))"
CMD ["eyepatch", "serve"]
