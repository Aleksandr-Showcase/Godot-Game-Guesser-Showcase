<div align="center">

# Game Guesser Mobile

**Deterministic forward-chaining expert system for mobile game discovery — built with Godot 4, crash-safe storage, Bezier graph visualization, and procedural DSP audio.**

![Engine: Godot 4](https://img.shields.io/badge/Engine-Godot_4-478CBF?style=flat-square)
![Language: GDScript](https://img.shields.io/badge/Language-GDScript-1E6091?style=flat-square)
![Architecture: Expert System / Forward Chaining](https://img.shields.io/badge/Architecture-Expert_System_%2F_Forward_Chaining-0F2942?style=flat-square)
![Audio: Procedural DSP Audio](https://img.shields.io/badge/Audio-Procedural_DSP_Audio-00857C?style=flat-square)
![Target: Android Mobile](https://img.shields.io/badge/Target-Android_Mobile-D97706?style=flat-square)
![Repository: Public Code Showcase](https://img.shields.io/badge/Repository-Public_Code_Showcase-6D28D9?style=flat-square)

[![Watch Video Demo](https://img.shields.io/badge/Watch_Video_Demo-YouTube-FF0000?style=for-the-badge&logo=youtube&logoColor=white)](https://youtu.be/mI7ehAPlNXQ)

![Game Guesser Mobile Preview](assets/preview.png)

[Overview](#overview) · [Architecture](#architecture) · [Showcased Modules](#showcased-gdscript-modules) · [Tech Stack](#tech-stack) · [Repository Structure](#repository-structure)

**Godot 4 Expert System · Deterministic Forward Chaining · Procedural DSP Audio**

</div>

> [!IMPORTANT]
> **Public Code Showcase.** This repository presents a curated selection of isolated GDScript modules from **Game Guesser Mobile** strictly for technical portfolio review. The complete question graph (**116 decision nodes**), **48 game outcomes**, Godot scenes (`*.tscn`), project configuration (`project.godot`), art atlases, video cutscenes, and UI controller remain closed in the private repository. As a result, this showcase repository is intentionally non-buildable.

## Overview

**Game Guesser Mobile** is an offline-first interactive expert system built on **Godot 4 (GDScript)** that recommends one of 48 curated mobile games through a spoiler-free sequence of 13 binary decisions (1 explicit opt-in + 12 deterministic A-vs-B preference comparisons). Instead of relying on opaque heuristics or external APIs, every session is backed by a formally verified decision graph, an explainable forward-chaining proof (`If … and if …, then …`), an interactive Bezier branching map, crash-safe local persistence, and zero-asset procedural ambient audio.

- **Video Walkthrough:** [Watch Video Demo on YouTube](https://youtu.be/mI7ehAPlNXQ)

### Core Engineering Highlights

| Area | Highlights |
|:--|:--|
| **Formally Verified Expert System** | Exhaustive graph validator (`validate_all`) checks all **4,096 game routes + 1 non-game exit** for depth invariants (13 steps), reachability of all 116 nodes and 48 outcomes, and zero discarded-candidate re-introduction. |
| **Explainable Forward Chaining** | Generates human-readable relative preference chains (`forward_chain`) from pure boolean answer arrays without leaking game titles before completion. |
| **Crash-Safe Canonical Persistence** | Atomic `.tmp` → `.bak` → rename writes, automatic `.bak` fallback recovery while preserving `.corrupt-*` files, v1→v2 schema migration, and tamper-proof archive import that reconstructs every session through `DecisionStore.replay()`. |
| **Algorithmic Graph Visualization** | Multi-level layout engine (`BranchBoard`) rendering cubic Bezier curves (`bezier_interpolate`) with zoom scaling, fog-of-war masking for unexplored nodes/outcomes, and highlighted explored edges. |
| **Hardened Cinematic Cutscene FSM** | Zero-UI Ogg Theora player (`CutscenePlayer`) with path-traversal rejection, binary `OggS`/`theora` header verification, `smoothstep` audio/video envelopes, focus-safe hold-to-skip, and startup/stall watchdogs. |
| **Zero-Asset Procedural DSP Audio** | Real-time PCM synthesizer (`AmbientAudio`) generating three seamless 8-second mono WAV loops (`sunset`, `rain`, `night`) using Fourier-bin frequency quantization, warm-started low-pass rain noise, 4× interpolation, and headless no-op safety. |

## Architecture

### High-Level Modular Architecture

The application separates pure domain logic (`DecisionStore`, `ProgressStore`) from custom 2D rendering (`BranchBoard`), resilient media playback (`CutscenePlayer`), and procedural audio synthesis (`AmbientAudio`):

```mermaid
flowchart TD
    UI["Application UI Controller (Private)"]

    subgraph Core["Expert System & Persistence Layer (src/core/)"]
        DS["DecisionStore\n(Graph Validator, Replay & Forward Chaining)"]
        PS["ProgressStore\n(Atomic Saves, Backup Recovery & Import Verification)"]
    end

    subgraph Visual["Custom 2D Visualization (src/ui/)"]
        BB["BranchBoard\n(13-Level Layout & Cubic Bezier Graph)"]
    end

    subgraph MediaAudio["Media & Procedural Audio (src/media/, src/audio/)"]
        CP["CutscenePlayer\n(FSM Ogg/Theora Player & Watchdogs)"]
        AA["AmbientAudio\n(Fourier-Quantized PCM Loop Synthesizer)"]
    end

    Data[("External Decision Graph JSON\n(116 Nodes · 48 Outcomes · Private)")]
    Disk[("Portable / User JSON Saves\n(.tmp / .bak / .corrupt)")]

    Data -->|"Loaded and formally verified"| DS
    DS -->|"Deterministic replay()"| PS
    PS -->|"Atomic write and crash recovery"| Disk
    DS -->|"Topology and nodes"| BB
    PS -->|"Visited edges and unlocked outcomes"| BB
    UI -->|"Answers and session state"| DS
    UI -->|"Drafts, archive and settings"| PS
    UI -->|"Mood, volume and ducking"| AA
    UI -->|"Premiere gate and skip lifecycle"| CP
    CP -.->|"Disables ambience during playback"| AA
```

### Decision Inquiry & Forward-Chaining Pipeline

```mermaid
flowchart LR
    A["Q000 Opt-In"] -->|"No"| EX["EXIT_PC\n(Non-Game Terminal)"]
    A -->|"Yes"| B["12 Anonymous A-vs-B\nComparisons"]
    B --> C["DecisionStore.replay()\n(Canonical Step Trace)"]
    C --> D["ProgressStore.complete_run()\n(Atomic Save + Unlock)"]
    D --> E["CutscenePlayer\n(Premiere Gate + Fade)"]
    E --> F["Forward-Chaining Proof\n(If ... and if ..., then Outcome)"]
```

## Showcased GDScript Modules

### 1. Expert System Core & Crash-Safe Persistence (`src/core/`)

- **[`decision_store.gd`](src/core/decision_store.gd)** — Pure `RefCounted` expert system kernel (`DecisionStore`). Parses external decision graph JSON, enforces schema version and structural integrity via exhaustive DFS traversal (`validate_all`) verifying 4,096 deterministic 13-step game routes plus the explicit `EXIT_PC` opt-out, executes side-effect-free path reconstruction (`replay`), and builds relative-comparison explanations (`forward_chain`).
- **[`progress_store.gd`](src/core/progress_store.gd)** — Production-grade local persistence (`ProgressStore`). Implements atomic file replacement (`.tmp` write + flush → `.bak` rotation → atomic rename), automatic recovery from `.bak` while preserving damaged originals as `.corrupt-*` snapshots, writable-directory probing with `user://` fallback, explicit v1→v2 save migration, and tamper-resistant archive import/export (8 MB cap, strict regex/date validation, and full canonical step reconstruction via `DecisionStore.replay()` so untrusted imported text or forged outcomes are rejected).

### 2. Interactive Decision Graph Visualization (`src/ui/`)

- **[`branch_board.gd`](src/ui/branch_board.gd)** — Custom `Control` canvas (`BranchBoard`) that arranges all 13 decision levels, 48 terminal outcomes, and exit nodes into a scalable coordinate grid. Renders smooth cubic Bezier connections (`bezier_interpolate`) in `_draw()`, highlights explored branches in gold, labels explored `Yes`/`No` transitions, masks undiscovered nodes/outcomes to prevent spoilers, and supports dynamic zoom scaling (`apply_scale`).

### 3. Hardened Media Playback (`src/media/`)

- **[`cutscene_player.gd`](src/media/cutscene_player.gd)** — Full-window cinematic video surface (`CutscenePlayer`) structured as an explicit 5-state FSM (`IDLE`, `STARTING`, `PLAYING`, `OUTRO`, `CLOSED`). Defends against path traversal, inspects raw binary headers (`OggS` + `0x80` + `theora`) before handing files to the decoder, applies `smoothstep` audio/video fade-in and fade-out envelopes, guards hold-to-skip gestures against inherited clicks and `NOTIFICATION_APPLICATION_FOCUS_OUT` events, and enforces startup/stall/duration timeouts with guaranteed resource cleanup.

### 4. Procedural DSP Audio & Unit Verification (`src/audio/`, `tests/`)

- **[`ambient_audio.gd`](src/audio/ambient_audio.gd)** — Zero-asset procedural synthesizer (`AmbientAudio`) that lazily generates and caches three 8-second 16-bit mono `AudioStreamWAV` loops (`sunset`, `rain`, `night`, ~1.1 MB total). Quantizes oscillator frequencies to exact Fourier loop bins to guarantee click-free phase continuity across loop boundaries, warm-starts the low-pass filter on periodic rain noise so first and last samples match, synthesizes at quarter rate with linear interpolation to prevent UI stalls, supports smooth exponential ducking, and stays completely inert in headless test environments.
- **[`ambient_audio_smoke.gd`](tests/ambient_audio_smoke.gd)** — Headless `SceneTree` unit/smoke test verifying `AmbientAudio` headless safety, volume clamping, PCM buffer sizing (`352,800` bytes per loop), peak amplitude bounds (no clipping), and loop-boundary seam continuity (`|first - last| <= 1.5 * max_delta`).

## Tech Stack

- **Engine:** Godot 4 (`4.x`, Compatibility / Mobile renderer)
- **Language:** GDScript (statically typed domain and media modules)
- **Target Platform:** Android Mobile & Desktop
- **Core APIs Used:** `RefCounted`, `Control` / `CanvasItem._draw()`, `AudioStreamWAV` (16-bit PCM synthesis), `VideoStreamTheora`, `FileAccess` / `DirAccess`, `RegEx`, `SceneTree` headless tests

## Repository Structure

```text
Godot-Game-Guesser-Showcase/
├── README.md
├── assets/
│   └── preview.png                 # Main screen UI preview
├── src/
│   ├── audio/
│   │   └── ambient_audio.gd        # Procedural Fourier-quantized PCM ambient synthesizer
│   ├── core/
│   │   ├── decision_store.gd       # Expert system kernel, forward chaining & graph verifier
│   │   └── progress_store.gd       # Atomic crash-safe persistence, migration & canonical import
│   ├── media/
│   │   └── cutscene_player.gd      # Hardened FSM Ogg/Theora cutscene player with watchdogs
│   └── ui/
│       └── branch_board.gd         # Multi-level decision tree layout & Bezier canvas renderer
└── tests/
    └── ambient_audio_smoke.gd      # Headless DSP unit test (PCM bounds, seam & clipping checks)
```

*(Note: `project.godot`, scenes `*.tscn`, full decision tree JSON, UI controller, fonts, art atlases, and video cutscenes are intentionally omitted.)*

---

<div align="center">

**Game Guesser Mobile** · Deterministic Godot 4 Expert System

*All rights reserved. Published strictly as a technical portfolio showcase.*

</div>
