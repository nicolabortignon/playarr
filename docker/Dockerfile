# syntax=docker/dockerfile:1
# Playarr: the server and the built web app in one image. Build from the repository root:
#   docker build -f docker/Dockerfile -t playarr .

FROM node:24-alpine AS build
# A toolchain for ssh2's optional native helpers (used by MEDIA_SOURCE=ssh/sftp only).
RUN apk add --no-cache python3 make g++ && npm install -g pnpm@10.32.1
WORKDIR /src
# Dependencies first, so source edits don't reinstall them.
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY apps/server/package.json apps/server/
COPY apps/web/package.json apps/web/
COPY packages/mix/package.json packages/mix/
COPY packages/shared/package.json packages/shared/
RUN pnpm install --frozen-lockfile
COPY . .
RUN pnpm build \
 && pnpm --filter @playarr/server deploy --prod --legacy /out/server \
 && rm -rf /out/server/dist /out/server/assets && cp -r apps/server/dist /out/server/dist && cp -r apps/server/assets /out/server/assets \
 && cp -r apps/web/dist /out/web \
 && chmod -R a+rX /out
# (Readable by any user whatever the source's permissions: the NAS's ACLs leave files 770, and the
# app runs as the NAS user, not root.)

FROM node:24-alpine
# ffmpeg measures each song (tempo, energy…) for the generated playlist covers.
# chromaprint provides fpcalc, for identifying songs by their sound.
RUN apk add --no-cache ffmpeg chromaprint rclone
WORKDIR /app
COPY --from=build /out/server ./server
COPY --from=build /out/web ./web
# More threads for disk and network work (default 4): image resizing and file reads shouldn't queue
# behind each other, or streams and pages wait.
ENV NODE_ENV=production \
    UV_THREADPOOL_SIZE=16 \
    HOST=0.0.0.0 \
    PORT=4000 \
    WEB_DIST=/app/web \
    DATA_DIR=/config \
    CACHE_DIR=/cache \
    FOLDER_ROOTS=/host \
    MEDIA_SOURCE=local
EXPOSE 4000
# Healthy while /api/health answers with the database working: the same check as compose.yaml's, which says why.
HEALTHCHECK --interval=30s --timeout=45s --start-period=5m --retries=3 CMD wget -q -O - http://127.0.0.1:4000/api/health | grep -qF '"database":{"ok":true' || exit 1
CMD ["node", "--disable-warning=ExperimentalWarning", "server/dist/index.js"]
