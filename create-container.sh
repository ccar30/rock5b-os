#!/bin/bash

docker run -it \
    --name=noble-workspace \
    -e TZ=Europe/Amsterdam \
    -v $(pwd)/build-framework:/build-framework \
    -w /build-framework \
    noble-workspace 
    