#!/bin/bash

docker run -it \
    --name=noble-workspace \
    --hostname=noble-workspace \
    --security-opt seccomp=unconfined \
    --cap-add SYS_ADMIN \
    -e TZ=Europe/Amsterdam \
    -v $(pwd)/build-framework:/build-framework \
    -w /build-framework \
    noble-workspace 
    