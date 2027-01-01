# Dream City

A Windows screensaver: an endless flight over a city made of light. Part Apple aerial, part demoscene, part Winamp, with a good dose of *Syndicate*.

![Dream City](docs/city.jpg)

Everything is generated on the GPU from a random seed, so no two runs are the same. There are no textures, models or other assets: around 30 million motes of light per frame, each one a pure function of block, index, seed and time.

## Install

1. Download `DreamCity.scr` from the [latest release](../../releases/latest).
2. Put it somewhere permanent, right-click it and choose **Install**. (On Windows 11 that may be under **Show more options**.)
3. Set the wait time and click **OK**.

The file isn't code-signed, so Windows may warn you the first time. Double-clicking it shows an About box; there are no settings.

**Needs** 64-bit Windows 10 or 11 and a DirectX 11 graphics card. It was built and tuned on an RTX 5080 at 3440x1440, where it holds 120 fps. It lowers the detail automatically to suit slower cards, but no other card has been tested.

## What to look out for

- Landmarks that either show how they stand up (diagrids, braced cores, balanced cantilevers) or plainly hover over field emitters
- A space elevator, and launch pads with a rocket every three minutes
- Traffic that obeys its signals: cars queue, pull away, brake and turn right
- Commuter trains, hanging monorails, maglevs and vacuum tube pods, each at its own pace
- Airships, sky lanes, bridges, boats, building sites and biodomes
- Every few minutes the lights soften into long trails, and the colours move on

## Build

Needs Visual Studio with the C++ desktop workload (including CMake) and the Windows SDK.

```powershell
.\build.ps1      # makes build\Release\DreamCity.scr
.\install.ps1    # installs that build for the current user
```

| Command | What it does |
|---|---|
| `/s` | Run full screen |
| `/w [seed] [time]` | Run in a window; F5 reloads the shaders from source |
| `/shot <seed> <time> <file.png> [w h] [warmup]` | Save one exact moment |
| `/seq <seed> <time> <frames> <fps> <prefix>` | Save consecutive small frames |
| `/bench <seed> <time> <seconds> <log.txt>` | Measure full-screen performance |

`tools/traffic.py` (needs NumPy) simulates the street traffic rules and checks that no vehicles touch.

## How it works

`src/director.cpp` decides the camera, colours and mood for any moment. `shaders/common.hlsli` lays out the city. `shaders/splat.hlsl` places every mote in a compute shader and adds it to the image, with simple solid shapes (`occluder.hlsl`) hiding what should be behind buildings. Mist, light trails, bloom and tone mapping finish the frame.
