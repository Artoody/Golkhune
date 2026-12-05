# Golkhune · Space Greenhouse 🌱

Golkhune is a team project exploring a **camera-guided robotic greenhouse**, designed around an ESP32-based rover, a greenhouse camera, and a digital-twin workflow.

The rover is intended to inspect and water potted plants, navigate between plants, and refill at a water station. The key design constraint is that the rover localizes itself from the **single fixed greenhouse camera and visual reference tags**—not from onboard environment sensors.

This repository brings together the project’s simulator, firmware experiments, backend/frontend work, automation workflows, and technical documentation.

> **Project status:** The 3D simulator is the most complete, runnable demonstration in this repository. The physical two-board system and its server/digital-twin integration are described as a proposed demo architecture, not as a verified, fully operational hardware deployment. Simulator behavior has been syntax-checked, but browser/WebGL runtime behavior still needs human testing.

## Project at a glance

- **Greenhouse field:** a 150 × 150 cm square working area.
- **Vision:** one camera mounted on a curved, rotating rail observes the field and its visual tags.
- **Mobile rover:** four-wheel differential drive, a four-degree-of-freedom arm, a water pump, and a soil-moisture probe at the arm tip.
- **Targets:** two potted plants and a water-refill station, each identified by a tag.
- **Digital twin:** a 3D view intended to represent observed robot state, greenhouse telemetry, mission status, and planned paths.
- **Automation:** n8n is the proposed orchestration layer for AI-assisted monitoring and high-level mission requests. Safety checks and motion control remain local to the backend/device—not delegated to the AI model.

## System concept

### Intended hardware and control flow

```text
Greenhouse camera ──► Laptop vision / localization ──► Local backend
                                                        │
Operator dashboard ◄──────── Digital twin / state API ─┤
                                                        │
n8n / AI proposal ──► validated mission request ───────┤
                                                        ▼
                                              ESP32 device(s)
                                                        │
                                      motors · arm · pump · sensors
```

The proposed demonstration architecture uses two independently identified ESP32 boards connected to a laptop over a local Wi-Fi network. The laptop handles camera processing, state estimation, navigation, mission validation, and the API consumed by the operator dashboard.

**Important separation of responsibilities:**

- Computer vision estimates the rover pose from the greenhouse camera and reference tags.
- The backend validates commands, checks freshness and safety preconditions, and owns mission state.
- The device firmware enforces local motion/actuator limits and stops motion when command permission expires.
- AI may suggest a high-level mode or target; it does not directly control motors or bypass backend/device validation.

The hardware integration, board ownership/wiring, camera connection, and physical acceptance tests still need to be confirmed. See the [full project brief](docs/PROJECT_BRIEF_Space_Greenhouse.md).

## Repository layout

```text
.
├── backend/                  # Backend/API work
├── frontend/                 # Operator dashboard work
├── esp/                      # ESP32 firmware work
├── n8n/                      # Automation workflows
├── simulation/
│   ├── greenhouse_live/      # Browser-based 3D simulator and camera-stream server
│   └── README.md             # Simulator-specific instructions
├── docs/                     # Project brief and technical documentation
├── assets/                   # Project reference assets
├── esp32_wokwi.ino           # ESP32/Wokwi experiment
└── README.md
```

The folders represent the project work areas; their presence does not mean every service or hardware integration is complete.

## Run the 3D simulator

The simulator is currently the clearest end-to-end demonstration available in the repository.

**Requirements**
- Python 3
- Internet access for the simulator's CDN-hosted Three.js libraries and Google Fonts

**Windows**
1. Open `simulation/greenhouse_live/`.
2. Run `run.bat`.

**Any operating system**
```bash
cd simulation/greenhouse_live
python server.py 8000
```

Then open:

| Endpoint | Purpose |
|---|---|
| `http://localhost:8000/` | 3D greenhouse simulator |
| `http://localhost:8000/feed` | Live camera viewer |
| `http://localhost:8000/stream` | MJPEG stream for OpenCV or another client |
| `http://localhost:8000/latest.jpg` | Most recently received frame |
| `http://localhost:8000/status` | Stream status as JSON |

To publish simulated camera frames, enable **«پخش زندهٔ دوربین»** in the simulator.

### Simulator features

- Three.js greenhouse scene with a 150 × 150 cm field and curved camera rail.
- Camera/lens controls, including focal length, zoom, sensor size, resolution, and radial distortion.
- Visual-tag visibility analysis and camera-based localization using the four field-corner tags.
- Differential-drive rover with a four-axis arm and manual keyboard controls.
- Simulated irrigation, water droplets, per-pot soil moisture, and a refill station.
- Camera-estimate-based autonomous watering/refill routines.
- A specifications view documenting dimensions and PCB-related design assumptions.

### Keyboard controls

| Key | Action |
|---|---|
| `W` / `S` | Drive forward / backward |
| `A` / `D` | Turn |
| `Q` / `E` | Arm yaw |
| `R` / `F` | Shoulder |
| `T` / `G` | Elbow |
| `Z` / `X` | Gripper |
| `P` | Toggle pump |

The autonomous-navigation controls are in the simulator’s **«ناوبری خودکار»** panel. Pressing `W`, `A`, `S`, or `D` cancels autopilot.

For more detail, see [simulation/README.md](simulation/README.md).

## Navigation and localization

The design uses visual reference tags to estimate the camera pose and then the rover, plant, and station positions. The simulator uses tag IDs 0–3 for field corners, 4 for the rover, 5–6 for plants, and 7 for the water station.

The intended real-world navigation loop is:

1. Capture a fresh greenhouse-camera frame.
2. Detect reference tags and estimate rover position and heading.
3. Plan a path to a valid stopping point near the selected target.
4. Send short-lived motion commands to the rover controller.
5. Confirm arrival from fresh camera observations—not merely from the last command sent.
6. Stop when camera data or device communication becomes stale or invalid.

The simulator and proposed hardware plan are not yet identical implementations. In particular, the simulator runs its navigation logic in the browser, while the proposed hardware architecture places vision and motion control on the laptop backend. Marker format, update/freshness thresholds, and docking verification also require alignment and physical testing.

## Safety and engineering constraints

- **Freshness first:** stale camera estimates or lost robot communication must result in a safe stop.
- **Local limits:** motor and pump limits must be enforced on the device as well as validated by the backend.
- **No AI-to-actuator shortcut:** AI output is an untrusted proposal and must pass backend validation before execution.
- **Explicit watering conditions:** watering and tank filling require their own preconditions and measurable completion criteria.
- **Observed vs. planned state:** the digital twin must show the robot’s observed position separately from its planned path, including the age/quality of observations.
- **No unsupported hardware claims:** sensor readings, tank level, water flow, and docking success should be reported as measurements only when the hardware can actually verify them.

Several simulator parameters—including pump flow, tank capacity, ADC calibration, and accelerated evaporation—are assumptions for visualization, not validated physical measurements.

## Demo roadmap

The proposed integration should be validated in stages:

1. **Network and boards:** connect both device IDs, verify telemetry and acknowledged test outputs, and test reconnect/repeated commands.
2. **Camera and localization:** measure tag detection, position/heading error, and frame age at representative positions.
3. **Local motion:** test controlled movement and stopping on flat ground, including camera and network-loss cases.
4. **Digital twin:** verify initial-state loading, live updates, stale-state display, and recovery after refresh/disconnection.
5. **AI and actuators:** test invalid, duplicate, and late proposals before enabling watering or docking; add physical actuation only after wiring and safety checks.

These are proposed acceptance steps, not claims that the tests have already passed.

## Documentation

- [Complete Space Greenhouse project brief](docs/PROJECT_BRIEF_Space_Greenhouse.md) — simulator details, dimensions, camera model, irrigation assumptions, proposed hardware/demo architecture, open questions, and integration gaps.
- [Simulator guide](simulation/README.md) — how to run and operate the 3D simulator.

## Team workflow

1. Clone or fork the repository.
2. Work in the relevant project area and read its local documentation before changing shared interfaces.
3. Keep hardware assumptions, API contracts, units, coordinate conventions, and device IDs documented.
4. Never commit Wi-Fi passwords, API keys, tokens, or other secrets.
5. Validate changes against the simulator first where practical, then use the staged hardware acceptance plan before treating behavior as hardware-ready.

---

**Project principle:** observe the command, the real state, and the verified result.
