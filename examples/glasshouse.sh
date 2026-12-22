#!/usr/bin/env bash
# Creates a separate, standalone repository; does not modify Hyperverse.
set -euo pipefail
[[ $# -le 1 ]] || { echo "usage: bash examples/glasshouse.sh [destination]" >&2; exit 2; }
destination="$(realpath -m -- "${1:-glasshouse}")"
feral new glasshouse --cpp --destination "$destination"
cd "$destination"
feral use sdl3
feral use browser
feral use release
mkdir -p include
cat > include/simulation.hpp <<'CPP'
#pragma once

namespace glasshouse {
struct Simulation {
    unsigned tick{};
    constexpr void step() noexcept { ++tick; }
    [[nodiscard]] constexpr float x() const noexcept {
        const unsigned phase = tick % 240U;
        return static_cast<float>(phase < 120U ? phase : 240U - phase) * 4.0F;
    }
};
}
CPP
cat > src/main.cpp <<'CPP'
#include "../include/simulation.hpp"
#include <SDL3/SDL.h>
#include <SDL3/SDL_main.h>
#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#endif

namespace {
struct App {
    SDL_Window* window{};
    SDL_Renderer* renderer{};
    glasshouse::Simulation simulation{};
    bool running{true};
};
App app;
void frame() {
    SDL_Event event{};
    while (SDL_PollEvent(&event)) {
        if (event.type == SDL_EVENT_QUIT) {
            app.running = false;
        }
    }
    if (!app.running) {
#ifdef __EMSCRIPTEN__
        emscripten_cancel_main_loop();
#endif
        return;
    }
    app.simulation.step();
    SDL_SetRenderDrawColor(app.renderer, 15, 23, 32, 255);
    SDL_RenderClear(app.renderer);
    const SDL_FRect rect{80.0F + app.simulation.x(), 180.0F, 48.0F, 48.0F};
    SDL_SetRenderDrawColor(app.renderer, 80, 230, 180, 255);
    SDL_RenderFillRect(app.renderer, &rect);
    SDL_RenderPresent(app.renderer);
}
}
int main(int, char**) {
    if (!SDL_Init(SDL_INIT_VIDEO)) {
        SDL_Log("SDL_Init: %s", SDL_GetError());
        return 1;
    }
    if (!SDL_CreateWindowAndRenderer("Glasshouse", 640, 400, 0, &app.window, &app.renderer)) {
        SDL_Log("SDL_CreateWindowAndRenderer: %s", SDL_GetError());
        SDL_Quit();
        return 1;
    }
#ifdef __EMSCRIPTEN__
    emscripten_set_main_loop(frame, 0, 1);
#else
    while (app.running) {
        frame();
        SDL_Delay(16);
    }
    SDL_DestroyRenderer(app.renderer);
    SDL_DestroyWindow(app.window);
    SDL_Quit();
#endif
    return 0;
}
CPP
cat > tests/smoke.cpp <<'CPP'
#include "../include/simulation.hpp"
int main() {
    glasshouse::Simulation sim;
    for (unsigned i = 0; i < 120U; ++i) { sim.step(); }
    if (sim.x() != 480.0F) { return 1; }
    for (unsigned i = 0; i < 120U; ++i) { sim.step(); }
    return sim.x() == 0.0F && sim.tick == 240U ? 0 : 1;
}
CPP
cat > packaging/release.json <<'JSON'
{
  "schema": 1,
  "name": "glasshouse",
  "version": "0.1.0",
  "artifacts": [
    {"platform": "browser", "architecture": "wasm32", "source": "build/browser/browser-release/web", "format": "zip"}
  ]
}
JSON
cat >> README.md <<'MD'

## Glasshouse acceptance playground

A minimal SDL3 renderer and shared, deterministic simulation. Start with one
moving rectangle, not an existing game. Add graphics, assets, input, audio,
and browser automation independently as each capability is proven.

Fresh clone with no Feral gem installed:

~~~sh
cmake -S . -B build/native
cmake --build build/native
ctest --test-dir build/native --output-on-failure --no-tests=error
# Activate the Emscripten SDK, then:
bash tools/build-browser.sh Release
ctest --test-dir build/browser/browser-release --output-on-failure --no-tests=error
python3 tools/package-release.py
bash tools/serve-browser.sh Release
~~~

Visit http://127.0.0.1:12333/ and verify that the green rectangle moves.
Browser graphics require a real browser; Node-based CTest verifies only the
portable simulation. Release output is an ordinary static ZIP archive.
MD
git add -- include/simulation.hpp src/main.cpp tests/smoke.cpp packaging/release.json README.md
git commit -m "Add minimal native and browser SDL3 acceptance playground"
printf 'Glasshouse created at %s\n' "$destination"
