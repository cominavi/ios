#!/bin/sh
# Render App Store slides: ./render.sh <promax|ipad|duo|duo-inner|duo-outer|all> [slide numbers...]
exec python3 "$(dirname "$0")/render.py" "$@"
