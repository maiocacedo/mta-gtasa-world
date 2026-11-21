FROM alpine:3.20
RUN apk add --no-cache lua5.1 lua5.1-dev luarocks5.1 build-base findutils \
    && luarocks-5.1 install luacheck 1.2.0 \
    && apk del build-base
WORKDIR /workspace
CMD ["lua5.1", "tests/run_tests.lua"]
