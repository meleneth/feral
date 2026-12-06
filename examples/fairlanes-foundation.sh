#!/usr/bin/env bash
set -euo pipefail

feral new "${1:-adventure}"
cd "${1:-adventure}"

feral use entt
feral use sml
feral use eventpp
feral use json
feral use fmt
feral use catch2

feral library simulation
feral library presentation
feral link "${1:-adventure}" simulation
feral link "${1:-adventure}" presentation
feral link simulation EnTT::EnTT
feral link simulation Boost::sml
feral link simulation eventpp::eventpp

feral activate desktop
feral build
feral test
