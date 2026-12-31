#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$HOME/.blood/bin:$PATH"
mkdir -p build
blood build recor.main --opt 3 --lto full -o "$PWD/build/recor-metal-stack"
