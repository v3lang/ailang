# vlang-board 的容器镜像：多阶段构建。
#
# 构建阶段要 gcc + python3（编译器是 Python 驱动）；运行阶段只要 glibc 与
# libsqlite3 —— SQLite 是运行时 dlopen 的，所以镜像里不必带 sqlite3.dll。
#
# 构建（在仓库根执行，上下文必须是仓库根）：
#   docker build -f deploy/Dockerfile -t vlang-board:0.6.0 .
# 运行（数据目录挂出来，口令从环境变量传）：
#   docker run -d --name board -p 19600:19600 \
#     -e ADMIN_PASS='换成自己的口令' -v "$PWD/data:/app/data" vlang-board:0.6.0
FROM debian:bookworm-slim AS build

RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc libc6-dev python3 \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . /src

# --release 优先 gcc -O2；这里显式给 --cc gcc，避免容器里没有 TCC 时回退失败。
RUN python3 vlib/compiler/vcc.py examples/web/board/main.v \
      -o /out/board --release --cc gcc

FROM debian:bookworm-slim

# libsqlite3-0 提供 libsqlite3.so.0（运行期 dlopen）；curl 供 HEALTHCHECK 用。
RUN apt-get update \
 && apt-get install -y --no-install-recommends libsqlite3-0 curl \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=build /out/board /app/board
COPY examples/web/board/templates /app/templates
COPY examples/web/board/public /app/public
COPY examples/web/board/i18n /app/i18n
RUN mkdir -p /app/data

ENV PORT=19600
EXPOSE 19600
VOLUME ["/app/data"]

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD curl -fsS "http://127.0.0.1:${PORT}/healthz" || exit 1

# 口令走 ADMIN_PASS；默认值只用于本地试跑，生产必须覆盖。
CMD ["sh", "-c", "exec /app/board -host 0.0.0.0 -port \"${PORT}\" -db /app/data/board.db -admin-pass \"${ADMIN_PASS:-admin12345}\""]
