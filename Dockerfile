# MaxTune standalone worker — self-contained image.
# The TypeScript bundle is prebuilt (worker.mjs); this image only provisions
# native tooling and runtime dependencies. Build takes ~1-2 minutes.
FROM node:22-alpine
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1
# free tiers are memory-constrained — keep node from over-allocating
ENV NODE_OPTIONS=--max-old-space-size=384

# ffmpeg-static and sharp are the worker bundle's external npm dependencies.
COPY package.json package-lock.json* ./
RUN npm install --omit=dev

# Native tooling: python3 drives the Spotify/Amazon pipelines; ffmpeg libs
# support the static binary; amdl + the pinned venv come from the provision
# script (same one the main deployment uses — behavior cannot drift).
COPY tools ./tools
# gcompat + libstdc++ let the CGo-linked spotirip binary run on musl — without
# them it cannot even start (the provision smoke test catches and warns).
RUN apk add --no-cache bash curl python3 py3-pip libogg libvorbis opus opusfile \
        gcompat libstdc++ \
    && bash tools/provision-worker.sh \
    # ffmpeg-static's postinstall occasionally misses the binary download on
    # slim CI networks — retry it once rather than failing the whole image.
    && (ls node_modules/ffmpeg-static/ffmpeg >/dev/null 2>&1 \
        || node node_modules/ffmpeg-static/install.js \
        || true)

# The prebuilt worker artifact — copied last so tool/provision changes don't
# bust this layer, and worker-only updates rebuild in seconds.
COPY worker.mjs ./worker.mjs
RUN mkdir -p data

# Point the native tools at the provisioned venv python.
ENV NATIVE_PYTHON=/app/.venv-worker/bin/python
# PaaS platforms inject $PORT; 3101 is the local default for /ready + /live.
ENV PORT=3101
EXPOSE 3101

CMD ["node", "worker.mjs"]
