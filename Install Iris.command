#!/bin/bash
set -eu
cd "$(dirname "$0")"
make app
make install
open -R /Applications/Iris.app
