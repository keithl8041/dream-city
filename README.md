# Dream City

A Windows screensaver: an endless flight over a city made of light. Part Apple aerial, part demoscene, part Winamp, with a good dose of *Syndicate*.

![Dream City](docs/city.jpg)

Everything is generated on the GPU from a random seed, so no two runs are the same. There are no textures, models or other assets: around 80 million motes of light per frame, each one a pure function of block, index, seed and time.

## Install

1. Download `DreamCity.scr` from the [latest release](../../releases/latest).
2. Put it somewhere permanent, right-click it and choose **Install**. (On Windows 11 that may be under **Show more options**.)
3. Set the wait time and click **OK**.

To try it without installing, download `DreamCity.exe` instead and run `DreamCity.exe /s`. Any key, click or mouse movement exits.

The file isn't code-signed, so Windows may warn you the first time. Double-clicking it shows an About box; there are no settings.

**Needs** 64-bit Windows 10 or 11 and a DirectX 11 graphics card. It was built and tuned on an RTX 5080 at 3440x1440, where it holds 120 fps. It lowers the detail automatically to suit slower cards, but no other card has been tested.

## What to look out for

- Landmarks that either show how they stand up (diagrids, braced cores, balanced cantilevers) or plainly hover over field emitters
- A space elevator, and launch pads with a rocket every three minutes
- Traffic that obeys its signals: cars queue, pull away, brake and turn right, and people cross when their light allows
- Long, slow glides down between the towers, close enough to see crowds, market stalls, balconies and glass lifts
- Signs in an alphabet nobody can read, working cranes, delivery drones, and holograms over the parks
- Rare places: a container port, a stadium mid-match, a funfair, and a starship being built
- Commuter trains, hanging monorails, maglevs and vacuum tube pods, each at its own pace
- Airships, sky lanes, bridges, boats, building sites and biodomes
- Every few minutes the lights soften into long trails, and the colours move on

![A starship being built](docs/starship.jpg)

## Build

Needs Visual Studio with the C++ desktop workload (including CMake) and the Windows SDK.

```powershell
.\build.ps1      # makes build\Release\DreamCity.scr, and the same program as DreamCity.exe
.\install.ps1    # installs that build for the current user
```

Use the `.exe` for these. Windows drops the extra options when you launch a `.scr`.

| Command | What it does |
|---|---|
| `/s` | Run full screen |
| `/w [seed] [time]` | Run in a window; F5 reloads the shaders from source |
| `/shot <seed> <time> <file.png> [w h] [warmup]` | Save one exact moment |
| `/seq <seed> <time> <frames> <fps> <prefix>` | Save consecutive small frames |
| `/bench <seed> <time> <seconds> <log.txt>` | Measure full-screen performance |
| `/look <type> <which> <distance> <height> <file.png> [seed] [angle] [time]` | Photograph a landmark (0-14, listed in `common.hlsli`) or a park (100) |
| `/lows <seeds> <file.txt>` | List when the low passes happen |
| `/clear <seed> <seeds> <file.txt>` | Check how near the camera comes to buildings |

`tools/traffic.py` (needs NumPy) simulates the street traffic rules and checks that vehicles touch neither each other nor people crossing. `tools/pops.py` (needs NumPy and Pillow) looks for buildings that appear or vanish between frames.

## How it works

`src/director.cpp` decides the camera, colours and mood for any moment. `shaders/common.hlsli` lays out the city, and `layout.hlsl` builds the visible blocks from it once per frame. Six compute shaders then place the motes: `structure`, `detail`, `life`, `traffic`, `ground` and `effects`. Simple solid shapes (`occluder.hlsl`) hide what should be behind buildings, and nearby walls are drawn per pixel (`wall.hlsl`, `relief.hlsl`). Mist, light trails, bloom and tone mapping finish the frame.
