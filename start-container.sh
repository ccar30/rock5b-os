#!/usr/bin/env bash
set -euo pipefail

docker start noble-workspace && docker exec -it noble-workspace /bin/bash
