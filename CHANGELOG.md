# Changelog

All notable changes to EdgeFirst Camera will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

3.0.0 is a major release. It replaces the capture and encoding stack: the `videostream` library gives way to the `edgefirst-camera` SDK (V4L2, libcamera, file and mock backends) and the EdgeFirst HAL, and the service gains libcamera cameras, subcommands, readiness and watchdog support for systemd, and a supervised encoder pipeline. Topics and message types are unchanged apart from the differences listed under Breaking. The application and the SDK share version 3.0.0.

### Breaking

- `camera/frame` YUYV tensors are described as `[H, W, 2]`, where 2.12 used `[H, W]`: a packed format's shape ends in its elements per pixel.
- A named `CAMERA_MODE` (`1080p30`) is accepted only when the camera reports it; otherwise startup fails and lists the modes the camera offers. File and mock sources cannot report modes.
- An explicit `CAMERA_SIZE` or `CAMERA_FPS` wins over `CAMERA_MODE`, with a warning. In 2.x the mode won.
- H.264 is off by default, as JPEG already was: enable it with `--h264` or `H264=true`. `camera.default` leaves both outputs off for the platform's BSP to turn on the one that suits it, and the 4K tiles turn on by themselves only while H.264 is on. 2.12 turned H.264 on by default (EDGEAI-1526).
- The `edgefirst_camera_app` library target is removed.
- The package is renamed `edgefirst-camera-app`; the binary is still `edgefirst-camera`.
- The capture pool is `CAMERA_BUFFERS` plus two while any encoder runs, so a unit with the default of 4 uses six capture buffers of contiguous memory.
- Exit statuses change to ones systemd names correctly in the journal: 2 invalid arguments or configuration, 66 camera or recording missing or busy, 68 Zenoh session failed, 69 no H.264 encoder or decoder, 75 camera delivered no frames in time, 70 an encoder stopped, 1 anything else. Units that match on `SuccessExitStatus=` or `RestartPreventExitStatus=` need reviewing.
- Under systemd, log lines reach the journal through journald only, no longer also as stdout text.
- When the unit enables it (`Type=notify` or `WatchdogSec=`), the service reports readiness after the first `camera/frame` and pings the watchdog only while frames are captured and every enabled encoder accepts them, so a stalled pipeline is restarted. Without `NOTIFY_SOCKET` nothing changes.

### Added

- `--h264-fps` (`H264_FPS`): the rate the H.264 encoder is set up for. `auto`, the default, takes 15, 30 or 60 fps, whichever is nearest the rate the camera reports (60 for the i.MX 95 `nxp/neo` pipeline, which reports 62.61); `measure` watches the camera for up to 3 s first and takes the rate it delivers; a number sets it (EDGEAI-1538).
- The application logs the frame rate the camera delivers once measured and whenever it changes, and corrects a recording's sidecar to it, so the recording plays back at the speed it was captured (EDGEAI-1538).
- The application captures from libcamera cameras (`--source libcamera:<id>`) in NV12 into libcamera's buffers, and accepts `CAMERA_MODE` for them through the libcamera probe (EDGEAI-1540).
- `edgefirst-camera` SDK crate (`crates/camera`): a camera capture API that delivers frames as `edgefirst-tensor` tensors with capture metadata and wall-clock acquisition time, plus the `mock` backend (EDGEAI-1518).
- `SlotTable`: slot ownership shared by every backend. A buffer is never handed back to the driver while a frame references it, frames keep their memory across `stop()` and closing the camera, and caller-provided pools are validated at `start()` with a reason and slot for any refusal (EDGEAI-1519).
- V4L2 capture backend for the SDK (`/dev/videoN`, feature `v4l2`, default on Linux) over `edgefirst-v4l2` (EDGEAI-1520).
  - Exclusive device lock, format and frame-rate negotiation reported in `config()`, enumeration of formats, sizes and rates for `enumerate()`, `probe()` and `modes()`.
  - Import into SDK-allocated contiguous (CMA) buffers or caller-provided tensors, Export over `EXPBUF` (including two-buffer `NV12M`), and `Auto`, which probes Import at `start()` and falls back to Export only for SDK buffers. Caller pools are never replaced: a refusal is `BuffersRejected`; contiguous memory that cannot be allocated is `ContiguousUnavailable`.
  - Frames carry the capture clock and source from the buffer flags and their acquisition time. Frames held across `stop()` or close keep their memory, and the device reopens at once.
  - Mirror, exposure, gain, white balance, frame rate and any V4L2 control by ID; the i.MX 8M Plus ISP flip quirk.
  - The `probe` example reports what a camera negotiates and delivers on a platform.
  - Drivers that answer `VIDIOC_ENUM_FRAMESIZES` with an error (NXP's `mxc-isi_v1`) list the standard sizes `VIDIOC_TRY_FMT` takes unchanged, with unknown rates, instead of no formats.
- `Camera::measured_frame_rate`: the rate a camera delivers, frames over time from capture timestamps across its latest second or so, next to the rate the driver reports in `config()`. `Camera::restart_frame_rate_measurement` starts it again for a caller that stopped reading (EDGEAI-1538).
- libcamera backend for the SDK (`libcamera:<id>`, feature `libcamera`, default on Linux) for libcamera 0.5 and newer (EDGEAI-1540).
  - `edgefirst-libcamera-sys` (`crates/libcamera-sys`): a C shim over libcamera with a stable ABI (`shim/`, built with meson), its run-time loader, which picks the shim built for the installed libcamera minor, and a mock of the ABI for tests without libcamera.
  - The shim builds against both C++ APIs of libcamera's spans, `libcamera::Span` (to 0.7) and `std::span` (0.8, and Raspberry Pi's 0.7, which gets a `libcamera-0.7-rpi` build of its own). A shim whose symbols do not match the installed libcamera now fails at load, and the next one is tried, instead of ending the process at its first call (EDGEAI-1537).
  - libcamera's own buffers (Export), as one tensor or two planes; requeue with `Request::reuse`; completions through an eventfd that is the `WaitHandle`.
  - Controls checked against the camera's `ControlInfoMap` and reported, mirroring through `orientation`, and the frame rate libcamera's frame duration reports, with the delivered rate measured from sensor timestamps, since some pipelines ignore the requested rate or misreport it.
  - `SensorTimestamp` as `CLOCK_MONOTONIC`, at frame start on the RPi and frame end elsewhere; `probe()` reads each size's `FrameDurationLimits`; `set_libcamera_pipelines` for the i.MX 95 `nxp/neo` match list.
- Systemd integration (`NOTIFY_SOCKET`): `READY=1` after the first `camera/frame` is published, and `WATCHDOG=1` while frames are captured and every enabled encoder (H.264, JPEG, tiles) has accepted a frame within the last 10 s, including while a camera that is not ready is retried. The recommended unit uses `Type=notify`, `WatchdogSec=30`, `Restart=always` and `RestartPreventExitStatus=2 69`, since neither a bad configuration (2) nor a missing codec (69) is fixed by a restart. Without `NOTIFY_SOCKET` (`Type=simple`, or run by hand) nothing changes.
- `EDGEFIRST_CODEC_V4L2_ENCODER=/dev/videoN` pins the H.264 encoder node; without it the HAL opens every `/dev/video*` node to find one. Boards with fixed devices, such as the Maivin (camera `/dev/video3`, encoder `/dev/video0`), set it together with `CAMERA`.
- An encoder that fails ends the service: if an encoder thread exits or panics, or keeps failing, the service exits with status 70 so systemd restarts it, instead of streaming on without H.264 or JPEG.
- The periodic drop line reports each output against the frames offered to it, for example `jpeg=127/300`.
- H.264 tiles for `file:` sources, encoded from the decoded frames.
- Development: a Rust 1.94.0 toolchain pin (EDGEAI-1518); the V4L2 ioctl ABI check on every pull request (`make abi-check`) (EDGEAI-1530); SDK capture benchmarks and the on-demand `Camera benchmarks` workflow (`make bench-capture`) (EDGEAI-1530); the platform validation suite `tests/board.rs` and the board lane on the i.MX 8M Plus (V4L2), and on the i.MX 95 and Raspberry Pi 5 (libcamera) (EDGEAI-1532, EDGEAI-1538, EDGEAI-1537); the board tests' capture size and rate from `EDGEFIRST_CAMERA_SIZE` and `EDGEFIRST_CAMERA_FPS`, and their runs on boards without a CMA heap, for testing by hand on boards such as the IQ-9075 EVK (EDGEAI-1533); a shim build for libcamera 0.5 to 0.8, and Raspberry Pi's 0.7, on x86_64 and aarch64 with an imports check (EDGEAI-1540); and `scripts/parity.sh`, with the `parity` example, which compares the installed service with a new build on a Maivin (EDGEAI-1529).
- Caller-pool validation rejects memory the tensor crate reports as non-contiguous while contiguity is required (EDGEAI-1520).
- `schemas` feature: `schema::FrameTensor` maps a `Frame` to an `edgefirst_msgs/CameraFrame` tensor (addressing-grid shape, byte strides at the real pitch, tensor-ABI storage kind and dtype, one plane per buffer plane, colorimetry), with `schema::stamp` and `schema::ntp64` giving the header stamp and the Zenoh sample timestamp of the same instant (EDGEAI-1521).
- File source for the SDK (`file:<name>.h264` with its `<name>.json` sidecar, feature `file`): plays a recording through the platform's V4L2 H.264 decoder (EDGEAI-1524).
  - Frames are paced at the sidecar's rate or a requested one and stamped at delivery like live frames; `config()` reports the size, rate and colorimetry.
  - `Frame::encoded()` carries the access units behind each frame, so forwarding them reproduces the recording byte for byte.
  - `CameraBuilder::looping` restarts the file with `seq` continuous; without it the end is `ErrorKind::EndOfStream`. `Camera::extras()` returns the sidecar's other fields (`camera_info`, `tf_static`) as JSON.
  - Units the decoder rejects and bytes outside any access unit are skipped with a warning.
  - Frames own their decoded pictures, and `Frame::tensor()` borrows the tensor, so no caller keeps reading a buffer after it goes back to the driver or decoder.
- `Sidecar` in the SDK (feature `file`) reads and writes the version 1 recording sidecar; whole rates are written as integers and unspecified colorimetry as empty labels (EDGEAI-1525).
- Application flags (EDGEAI-1526):
  - `--source` / `SOURCE` selects the frame source: a device path, `libcamera:<id>`, `file:<name>.h264`, or `mock[:WxH@fps]`. Unset uses `--camera` / `CAMERA`.
  - `--camera-fps` / `CAMERA_FPS` requests a capture rate, or sets the playback rate of a `file:` source.
  - `--memory` / `MEMORY` (`auto`, `import`, `export`) selects how capture buffers are allocated.
  - `--exposure`, `--gain` and `--white-balance` (`EXPOSURE`, `GAIN`, `WHITE_BALANCE`) set camera controls to `auto` or a value; a camera without the control logs a warning.
- JPEG output for `file:` sources, compressed from the decoded frames (EDGEAI-1525).
- The application builds and runs on macOS and Windows against the `mock` source, publishing `camera/frame` with its planes inline. There is no camera backend or H.264 encoder there yet: `--h264` stops it at startup with a message to leave it off. Ctrl+C and Ctrl+Break stop it on Windows, and journald logging is Linux-only (EDGEAI-1528).
- Subcommands (EDGEAI-1527); without one the program runs the service as before:
  - `devices [--json]` lists cameras with their formats, sizes, rates and named modes.
  - `info [--json]` lists the cameras and whether an H.264 encoder (with its inputs) and decoder are available.
  - `record <out.h264>` captures and records the H.264 stream with its sidecar without publishing, until `--frames`, `--duration` or a signal.
  - `convert <in.h264> <out.mp4>` muxes a recording into MP4 in software, at `--fps` or the sidecar's rate.
- V4L2 backend on vvcam releases that reject `S_PARM` (Maivin): the requested frame rate is set through the ISP's `s.fps` JSON command once streaming, so 1080p30 is captured at 30 fps instead of the mode's 60, and `EAGAIN` from `S_FMT` while `isp_media_server` restarts is `NotReady`, so callers retry instead of failing (EDGEAI-1532).
- Exit statuses that systemd names for their meaning in the journal: 2 `INVALIDARGUMENT`, 66 `NOINPUT` (camera not found), 69 `UNAVAILABLE` (no encoder or decoder), 68 `NOHOST` (Zenoh session), 75 `TEMPFAIL` (camera timeout), 1 otherwise (EDGEAI-1527).
- A camera that stops delivering after it started (an ISP daemon restart on vvcam, a USB reset) is opened again in the running service, with the startup retry, while the encoders keep running and `seq` continues; the service exits for systemd only when the reopened camera delivers a different stream or nothing at all (EDGEAI-1532).
- `mediafoundation:<id>` and `avfoundation:<id>` sources, with `Backend::MediaFoundation` and `Backend::AvFoundation`, for the Windows and macOS backends to come. Until a build has the backend, `open()` fails with `NotFound` (EDGEAI-2679).
- `CaptureClock::Qpc`: the Windows performance counter, in which Media Foundation stamps samples. `RealtimeClock` converts it, and the mock and file sources stamp frames in it on Windows (EDGEAI-2679).
- `ErrorKind::PermissionDenied` for a camera the operating system refuses access to, as the macOS and Windows privacy settings do; the message says where to allow it, and the application exits with 77 (`NOPERM`) (EDGEAI-2679).
- `media-foundation` backend for Windows, on by default: captures `mediafoundation:<id>` cameras (symbolic link or index) into D3D11 tensors in NV12, YUYV or BGRA, repacking I420, YV12, UYVY and RGB formats without colour conversion, with `Qpc` timestamps, the measured frame rate, exposure, gain, white balance and frame-rate controls, enumeration and probe (EDGEAI-1546).
- The application captures from Windows cameras (`--source mediafoundation:<id>`) in NV12, or in the camera's current format when it has no NV12, and `devices` lists them (EDGEAI-1546).

### Changed

- The application captures through the `edgefirst-camera` SDK instead of `videostream`, converts and scales through `edgefirst-image` (OpenGL, G2D or CPU) and encodes H.264 through `edgefirst-codec` (EDGEAI-1525).
  - The SDK allocates the capture pool in contiguous memory, at the pitch the driver negotiates. A device that refuses it falls back to the driver's own buffers. `MEMORY=auto` prefers CMA, uses the system DMA-BUF heap on a machine with no `linux,cma` heap, such as a desktop, and uses the driver's buffers when no heap can be opened; a CMA heap that is full or not accessible, and explicit `MEMORY=import` without one, are still errors (EDGEAI-1533).
  - While any encoder runs, the pool is `CAMERA_BUFFERS` plus two, because frames waiting for or being read by an encoder hold their buffer. `CAMERA_BUFFERS` keeps its meaning for `camera/frame` subscribers and defaults to 4.
  - Camera devices are asked for YUYV, which the encoders take directly; a device without it is captured in its current format.
  - A camera that cannot mirror, or rejects the mirror control, is mirrored in the JPEG and H.264 outputs instead, and `camera/frame` is published unmirrored with a warning.
  - The ISP retry at startup keys on the SDK's `NotReady` (`ENOENT` on open, or no first frame in time).
  - Drop warnings report frames dropped at full encoder queues. Frames the camera loses are not reported, because no signal for them holds across cameras (EDGEAI-1540).
  - The measured and reported frame rates follow the camera instead of describing its first frames: `measured_frame_rate` keeps measuring, and with libcamera `config().frame_rate` follows the frame duration (EDGEAI-1540).
  - A recording's sidecar ends at the rate at which the frames in the file last as long as the capture did, so a recording keeps its duration if the camera's rate changed or the encoder missed frames (EDGEAI-1540). Each write replaces the sidecar whole, through a temporary file of its own, created exclusively, and a rename, so an interrupted write leaves the previous one (EDGEAI-2677).
  - H.264 tiles are encoded at the quadrant's size, up to 1920x1080, through the encoder's crop where the device can express it.
- H.264 streams are encoded as 2.x encoded them: constant bitrate, a key frame every second, High profile at the lowest level that fits, and `--h264-bitrate auto` at 0.16 bits per pixel (about 10 Mbps at 1080p30). An encoder without the profile or level controls uses its defaults with a warning (EDGEAI-1529).
- Under systemd, log lines reach the journal once, through journald, instead of also as stdout text (EDGEAI-1529).
- `camera/frame` tensors name their format with the HAL wire names (`YUYV`, `NV12`, ...), and NV12 frames describe their chroma plane (EDGEAI-1525).
- Replay is the `file:` source: `--source file:<name>.h264` republishes the recorded H.264 verbatim, publishes the decoded frames on `camera/frame`, and takes `camera/info` and `tf_static` from the sidecar. Outputs keep the recording's size, and `MIRROR` and `STREAM_SIZE` do not apply. `--replay` / `REPLAY` remains as a deprecated alias, and `REPLAY_FPS` as an alias of `CAMERA_FPS` (EDGEAI-1525, EDGEAI-1526).
- `CAMERA_MODE` is shorthand for `CAMERA_SIZE` plus `CAMERA_FPS`, accepted only when the camera reports the mode. The 2.12 rate-only form (`30FPS`) is accepted as a deprecated alias for `CAMERA_FPS`, with a warning (EDGEAI-1526).
- `camera.default` documents the new variables and carries commented entries for the i.MX 95-only `LIBCAMERA_PIPELINES_MATCH_LIST=nxp/neo` (EDGEAI-1526) and `EDGEFIRST_CODEC_V4L2_ENCODER`.
- The JPEG stage always compresses the newest frame: a frame that arrives while one is waiting replaces it, and the replaced frame counts as a drop.
- The capture pool no longer creates a GL context. In the default H.264-direct configuration GL is never initialised, which lowers memory use.
- The SDK takes every V4L2 code from `edgefirst-v4l2` (EDGEAI-2202).
- The SDK and the application use HAL 0.42 (`edgefirst-tensor`, `edgefirst-image`, `edgefirst-codec`). Its `edgefirst-image` no longer samples NV12 through the Vivante driver's external sampler, which could lock up the i.MX 8M Plus GPU until a reboot (EDGEAI-1531).
- An H.264 encoder that takes only NV12, such as the IQ-9075's, is fed frames converted to NV12 when it takes neither the capture format, YUYV nor RGBA (EDGEAI-1531).
- The application takes `kanal` 0.1.1 from crates.io instead of a git revision, so the package can be published (EDGEAI-1531).
- Release binaries are linked against glibc 2.35, so they run on Ubuntu 22.04 and other systems with glibc 2.35 or newer. Releases also attach a prebuilt libcamera shim for each supported libcamera minor and architecture, plus Raspberry Pi's 0.7 (EDGEAI-1531).
- Releases are built from the release branch and published when the release pull request merges: `edgefirst-libcamera-sys`, `edgefirst-camera` and `edgefirst-camera-app` go to crates.io, and the binaries, shims, `camera.default` and the SBOM go to the GitHub Release (EDGEAI-1531).
- NOTICE names every component in the SBOM, transitive dependencies included (EDGEAI-1531).
- The repository is a Cargo workspace; the application package is renamed `edgefirst-camera-app` (EDGEAI-1518).
- Documented that `MIRROR` exists to publish the image in its natural orientation, and that downstream consumers such as fusion assume a natural image whose TF and calibration do not encode the mount rotation (EDGEAI-2021).

### Removed

- The `edgefirst_camera_app` library (`image` module), the G2D and DMA-heap code, the videostream dependency, and the image and encoder benchmarks; the HAL covers them (EDGEAI-1525).

## [2.12.0] - 2026-10-01

Configurable capture buffer count. Wire format is unchanged from 2.11.0.

### Added

- `CAMERA_BUFFERS` / `--camera-buffers` sets the number of V4L2 capture buffers (2–32). Unset keeps the videostream default of 4. Subscribers of `FRAME_TOPIC` must read each frame within about `CAMERA_BUFFERS - 1` frame periods before its DMA buffer is overwritten, so a deeper pool gives the model and fusion services more time to convert frames they pair with slower sensors (EDGEAI-1940).

## [2.11.0] - 2026-09-26

Camera-mode selection and wall-clock-correct timestamps. Wire format is
unchanged from 2.10.1.

### Added

- `CAMERA_MODE` / `--camera-mode` is a first-class capture mode: combined
  `SIZExFPS` values (`VGA30`, `WVGA15`, `540p24`, `720p30`, `1080p30`,
  `4K30`) and FPS-only (`30FPS`). Combined modes override `CAMERA_SIZE`;
  FPS-only leaves resolution to `CAMERA_SIZE` or the live device
  (EDGEAI-1445). The parsed FPS is the expected capture rate for the
  encoder, sidecar, and low-FPS warning even if `VIDIOC_S_PARM` is
  unsupported, so an intentional 30 FPS cap no longer logs "configured
  for 60".
- The V4L2 timestamp clock and source (end of frame or start of exposure) reported by the capture driver are logged once at startup, with a warning if the clock is not `CLOCK_MONOTONIC`. Requires videostream 2.6.0 (EDGEAI-1938).

### Changed

- `CAMERA_SIZE` is optional. Unset `CAMERA_MODE` and `CAMERA_SIZE` probes
  the live camera (`VIDIOC_G_FMT` / `VIDIOC_G_PARM`) and fails only if
  that query cannot answer. The shipped `camera.default` leaves both
  empty; product images (Maivin `1080p30`) override via bbappend.
- `camera/info` is stamped with the acquisition time of the frame it accompanies, and its Zenoh sample timestamp matches, instead of a stamp taken once at startup and a publish-time Zenoh timestamp (EDGEAI-1938).
- `tf_static` is re-stamped at each 1 Hz republish, with the Zenoh sample timestamp equal to the header stamp (EDGEAI-1938).
- Pre-epoch times clamp to the epoch in both the header stamp and the Zenoh timestamp; previously the header could carry a negative time while the Zenoh timestamp clamped (EDGEAI-1938).
- Dependencies updated: videostream 2.6.0, zenoh 1.10.1, clap 4.6.7 and dma-buf 0.5.0; development dependencies criterion 0.8.2 and serial_test 4.0.1.

### Fixed

- Frame stamps follow wall-clock steps without a restart. The `CLOCK_REALTIME - CLOCK_MONOTONIC` offset was measured once at startup, so on a unit without a working RTC every frame-tied topic stayed in the pre-sync clock domain (475 days behind in the field) until the service restarted. The offset is now measured at every conversion and a step is logged once (EDGEAI-1938).
- The H.264, JPEG and tile encoders receive the stamp computed once per frame by the capture loop, so every representation of a frame carries an identical `header.stamp` (EDGEAI-1938).

## [2.10.1] - 2026-09-07

Patch release for EDGEAI-1094. Argument parsing only; no wire-format or
configuration-key changes from 2.10.0.

### Fixed

- Empty environment variables in `/etc/default/camera` (`KEY=""`) are now
  treated as unset so the documented default applies instead of failing to
  start. 2.9.1 cleared a hand-written list of five variables, which left
  every other option (`JPEG_QUALITY=""`, `MIRROR=""`, `JPEG=""`, ...)
  aborting with a clap parse error; the set is now derived from the
  argument definitions so it cannot drift, and the scrub runs before the
  tokio runtime starts any threads (EDGEAI-1094).

## [2.10.0] - 2026-09-05

Rides out the ISP startup race on Maivin, where the camera could fail to open
against an isp_media_server that was running but not yet serving. Wire format
is unchanged from 2.9.1, and behaviour on the stock NXP BSP is unchanged.

### Added

- The camera open is retried while the vvcam driver reports `EAGAIN`, meaning
  isp_media_server has not yet subscribed to the device's events. This closes
  a race the `camera.service` ExecStartPre chain cannot cover:
  `maivin-camera-wait-ready` proves only that `VIDIOC_QUERYCAP` answers and
  that the ISP logged no sensor-open failure, and it deliberately never
  attaches as a client, so the first real `VIDIOC_S_FMT` -- the camera's --
  could still land before the daemon was serving and fail the start.
  Retries are bounded to 15s and 6 attempts, after which the service fails and
  systemd's restart performs the heavier recovery (restarting the ISP via
  `maivin-camera-select-mode`).
- `EAGAIN` is reported by Au-Zone's `isp-vvcam` fork only. Stock NXP vvcam
  never returns it from this path, so on the standard BSP the retry predicate
  is never true, the open runs exactly once, and startup is byte-identical to
  2.9.1. The improvement is Maivin-only by construction rather than by
  configuration.
- `EBUSY` and `EINVAL` are deliberately *not* retried. Neither clears on its
  own -- leaked vvcam state and the isp_media_server double-client segfault
  both need the ISP restarted -- so retrying them would only delay the service
  restart that actually recovers them.
- A shutdown signal arriving mid-retry aborts the wait instead of running out
  the budget, so `systemctl stop` during a slow start no longer blocks with
  nothing yet to shut down. It also exits successfully rather than as an
  error: an intentional stop must not leave the unit in `failed`, which is
  the signal reserved for a camera that genuinely cannot start.

## [2.9.1] - 2026-09-04

Fixes a startup failure when the shipped `camera.default` is loaded via
systemd `EnvironmentFile`. Wire format is unchanged from 2.9.0.

### Fixed

- Empty environment variables (`RECORD=""`, `REPLAY=""`, `REPLAY_FPS=""` in
  `camera.default`) no longer abort argument parsing at startup. systemd
  exports `KEY=` as an empty string, not as unset; clap treated that as a
  value-taking flag with no value. Set-but-empty vars are now cleared before
  `Args::parse()`, consistent with how `CAM_INFO_PATH`, `CONNECT`, and
  `LISTEN` already behave (#17).

## [2.9.0] - 2026-09-03

Capture-rate honesty for the H.264 encoder, H.264 on by default, configurable
JPEG quality, and capture-loop resilience. Wire format is unchanged from 2.8.0.

### Added

- Dropped-frame counters. Frames discarded because an encoder channel was
  full were previously invisible -- the discard arm was empty -- so an
  operator could not tell a captured frame from a discarded one, or know
  a recording had holes. Drops are now counted per sink and summarised in
  one rate-limited log line every 10s (EDGEAI-1403).
- `camera.default` documents `RECORD`, `REPLAY`, `REPLAY_LOOP` and
  `REPLAY_FPS`, which were settable from the environment but undocumented.
  `RECORD` writes continuously with no size cap or rotation, so leaving it
  set will fill the filesystem; that is now stated (EDGEAI-1403).

### Changed

- The H.264 frame queue holds three frames instead of one. This is not
  what fixed the dropped frames above, and it changes nothing while the
  encoder keeps up -- the queue stays empty and latency is unchanged. It
  only matters under saturation, where it trades up to two frames of
  latency for frames that would otherwise be discarded outright:
  measured 6.9% loss down to 5.1% with JPEG encoding running
  (EDGEAI-1403).
- H.264 output is now on by default. It was off unless `--h264` or
  `H264=true` was given, so a bare `edgefirst-camera` published no video
  at all. The service never saw this -- `/etc/default/camera` sets
  `H264=true` -- but it caught out every manual run. `--h264 false` and
  `H264=false` still turn it off (EDGEAI-1230).
- JPEG encodes at quality 85 by default instead of a hardcoded 100, and
  the quality is configurable via `--jpeg-quality` / `JPEG_QUALITY`
  (1-100). Measured at 1080p30 on a Verdin iMX8MP, this recovers about 3
  percentage points of CPU; enabling JPEG at all costs about 77, so
  quality is a weak lever and the setting is documented as such
  (EDGEAI-1230).
- SBOM CI installs its pinned Cargo tools with their published lockfiles,
  preventing newly released transitive dependencies from breaking release
  artifact generation.

### Fixed

- The H.264 encoder is now told the frame rate the camera is actually
  configured for, read from the driver with `VIDIOC_G_PARM`, instead of a
  hardcoded 30. On a 1080p60 sensor the encoder was being told half the
  real rate, and that -- not queue depth -- was what made the capture
  path drop frames: measured 26 of 3600 frames lost over 60s before, and
  0 of 3601 after, on an otherwise idle device (EDGEAI-1403).
- The low-frame-rate warning compares against the configured rate rather
  than a fixed 30, so it can actually fire. At 1080p60 it previously
  could not warn until capture had collapsed below 27fps -- more than a
  55% drop went unreported (EDGEAI-1403).
- Recording metadata records the real capture rate rather than 30.
- Tile frame pacing is now phase locked to the requested rate. It
  restarted its interval from the instant a frame was *accepted*, so
  jitter pushed each deadline later and the error accumulated: a 30fps
  source asked for 15 measured 11.5, and asked for 10 measured 8.5. The
  deadline now advances by exactly one interval, and the interval is
  computed in nanoseconds rather than truncated milliseconds
  (EDGEAI-1230).
- `STREAM_SIZE` larger than `CAMERA_SIZE` is rejected at startup with an
  error naming both settings. The ISP scales down but never up, so the
  combination produced a stream the WebUI would not display, with no
  diagnostic (EDGEAI-1230).
- A failed camera read no longer kills the process on the first failure.
  `vsl_camera_get_data` reports a timeout by returning NULL, leaving
  `videostream` to surface whatever `errno` happened to hold, so the
  error cannot be trusted to distinguish a transient gap from a dead
  camera. The capture loop now spends a budget of 5 consecutive failures
  before giving up, logging each retry (EDGEAI-1403).
- `H264_TILES_FPS=0` no longer divides by zero and takes the tile
  encoder threads down silently. Zero now means no limit, and is
  documented as such (EDGEAI-1403).
- Topic and frame-ID options are now settable from the environment.
  `--frame-topic`, `--info-topic`, `--jpeg-topic`, `--h264-topic`,
  `--h264-tiles-topics`, `--base-frame-id` and `--camera-frame-id` had a
  command-line flag but no `env` binding, so `FRAME_TOPIC` and friends
  were silently ignored -- including from `/etc/default/camera`, which
  systemd applies as an `EnvironmentFile`. All seven are now documented
  in `camera.default` (EDGEAI-1438).
- A calibration file that cannot be loaded no longer aborts the node.
  `CAM_INFO_PATH` pointing at a missing, unreadable, malformed, or
  structurally invalid JSON is now reported with a warning and the node
  continues on the same built-in defaults it uses when no calibration is
  configured, so `camera/info` keeps publishing. Calibration only
  describes the geometry on that one topic; losing it should not take the
  capture pipeline down, nor starve a subscriber that requires
  `camera/info` to exist (EDGEAI-1441).

## [2.8.0] - 2026-09-01

Hostname-namespaced Zenoh keys and the `edgefirst-schemas` 4.0 `CameraFrame`
layout. Consumers must subscribe to `{hostname}/camera/…` and
`{hostname}/tf_static`, and parse `CameraFrame` as Header + seq + Tensor.

### Changed

- Document that `MIRROR=both` (vflip+hflip) is required by default for the
  upside-down Maivin/Raivin sensor mount.
- Set the Zenoh session namespace to the system hostname and drop the `rt/`
  prefix from default key expressions. Wire keys are `{hostname}/camera/…`
  and `{hostname}/tf_static` (EDGEAI-1396).
- Bumped `edgefirst-schemas` from 3.1.0 to 4.0.0. `CameraFrame` is now
  `Header` + `seq` + an embedded `Tensor` (byte-identical to
  `TensorStamped`); width, height, format, colorimetry, pid, and fence
  live on the tensor. Planes are `TensorPlane` (`handle: i64` instead of
  `fd: i32`). All buffer-backed messages use `Type::builder()` —
  `Type::new()` constructors were removed in 4.0.
- Updated remaining Cargo dependencies to current crates.io releases,
  including `zenoh` 1.6.2 → 1.10.0, `videostream` 2.5.1 → 2.5.3,
  `g2d-sys` 1.2.0 → 1.3.1, and `tokio` 1.48.0 → 1.53.1.
- SBOM and Makefile no longer scan a local `g2d-sys/` tree (removed in
  2.6.0). crates.io `g2d-sys` 1.3.1 remains the dependency.
- `make test` runs lib and binary unit tests only. G2D image tests in
  `tests/test_image.rs` remain on-target (they need CMA/G2D).
- NOTICE lists `gethostname` 1.1.0 and records `dma-buf`/`dma-heap` as
  MIT (matching license-policy overrides, including transitive
  `dma-buf` 0.5.0).

### Removed

- Default key expressions no longer use the `rt/` prefix. Subscribe to
  `{hostname}/camera/…` and `{hostname}/tf_static` instead of
  `rt/camera/…` and `rt/tf_static`.
- `Type::new()` constructors for buffer-backed schema messages (removed
  in `edgefirst-schemas` 4.0; use `Type::builder()`). Plane file
  descriptors are `TensorPlane.handle: i64` instead of `fd: i32`.

## [2.7.0] - 2026-04-23

Full cutover to the `edgefirst_msgs/CameraFrame` schema from the legacy
`DmaBuffer`, plus new built-in record / replay of the H.264 stream for
reproducible tests and demos. Producer-side only; consumers must
migrate to `edgefirst-schemas` 3.1 and subscribe to `camera/frame` to
ingest camera data from this release forward.

### Added

- Publish `edgefirst_msgs/CameraFrame` on the new `camera/frame` topic
  (note: no `rt/` prefix per the schemas 3.1 convention for newly
  introduced topics). Each frame carries the V4L2 sequence counter via
  `CameraBuffer::sequence()`, camera-level colorimetry (color space,
  transfer, encoding, range) resolved once at `vsl_camera_init_device`
  time via `CameraReader::color_{space,transfer,encoding,range}`, and a
  single `CameraPlane` entry describing the plane-0 dma-buf fd, offset,
  stride, size, and used bytes.
- `--record <path>` (env `RECORD`): tap the live H.264 bitstream and
  write it to `<path>` as a raw Annex-B file. A `<path>.json` sidecar
  is written alongside at session start carrying colorimetry,
  `/camera/info`, and `/tf_static` — every piece of producer-global
  state not recoverable from the bitstream. Requires `--h264`. The
  file is flushed on every keyframe, bounding power-loss to at most
  one GOP.
- `--replay <path>` (env `REPLAY`): play back a previously recorded
  `.h264` + `.json` pair in place of a live V4L2 camera. Publishes on
  the same Zenoh topics and schemas as live capture — consumers
  cannot tell replay from live on the wire. The `rt/camera/h264`
  topic forwards the recorded Annex-B bytes verbatim (no re-encode);
  `camera/frame` is built from the decoded `videostream::frame::Frame`
  with colorimetry, `/camera/info`, and `/tf_static` sourced from the
  sidecar.
- `--replay-loop` (env `REPLAY_LOOP`): loop the replay back to the
  start on EOF instead of exiting. `CameraFrame.seq` continues to
  increment across loop boundaries — consumers see a single
  continuous monotonic stream matching the V4L2 / libcamera contract.
- `--replay-fps <N>` (env `REPLAY_FPS`): override the playback rate;
  defaults to the sidecar's recorded `fps`.
- See `ARCHITECTURE.md § Record and replay` for the sidecar JSON v1
  schema and the power-loss design rationale.

### Changed

- Bumped `videostream` dependency from 2.4.0 to 2.5.1 for the sequence
  counter and colorimetry accessors (new in 2.5) and MPLANE V4L2
  decoder support (new in 2.5.1) needed for the i.MX 95 Wave6 VPU.
- Bumped `edgefirst-schemas` dependency from 1.5.2 to 3.1.0. All
  messages (`CompressedImage`, `CompressedVideo`, `CameraInfo`,
  `TransformStamped`) now use the constructor + `into_cdr()` API; the
  runtime `serde_cdr::serialize` path is gone.
- Added `serde` as a direct dependency for sidecar serialization
  (previously pulled in transitively via `serde_json`).

### Removed

- **Breaking**: `--dma-topic` CLI argument and the `rt/camera/dma`
  topic. `DmaBuffer` is deprecated in schemas 3.1 and will be removed
  in 4.0; rather than dual-publish, the producer cuts over cleanly to
  `CameraFrame`. Downstream consumers (recorder, replay, HAL) must
  migrate to `camera/frame` and `edgefirst_msgs/CameraFrame` to
  continue receiving camera data.

### Known limitations

- Multi-fd / non-contiguous plane publishing is not yet supported;
  `CameraFrame` is emitted with a single `CameraPlane` entry covering
  the whole dma-buf. For NV12/YU12 on contiguous drivers (current i.MX
  case) that still exposes the full image correctly via plane-0
  stride. Deferred pending a videostream API that surfaces per-plane
  fds and offsets (tracked as a follow-up).
- Message buffers are allocated per publish by the schema constructor
  API. A follow-up will add a `serialize_into(&mut Vec<u8>, …)`
  variant to `edgefirst-schemas` so the steady-state hot path can
  reuse a single allocation per topic. No per-frame allocation
  regression relative to 2.6.1, which also allocated via
  `serde_cdr::serialize`.
- Replay is forward-only (no seek). `--replay` + `--jpeg` and
  `--replay` + `--h264-tiles` are rejected — recorded files carry
  only the main H.264 stream.
- Replay publishes a synthesized monotonic timestamp at the replay
  rate; the original V4L2 monotonic cadence is not preserved (the
  sidecar is stateless producer-global metadata only). Acceptable
  for the target use case of reproducible tests and demos; a future
  sidecar v2 could add per-frame timestamps if consumers need
  millisecond-accurate timing fidelity.

## [2.6.1] - 2026-04-22

### Fixed

- `rt/camera/dma` now publishes `DmaBuffer.stride` as the exact
  V4L2-negotiated bytes-per-line reported by the driver (plane 0), via
  the new `CameraBuffer::bytes_per_line()` accessor in videostream
  2.4.0 (EDGEAI-1239). Previously hard-coded to `width`, which produced
  sheared frames on drivers with hardware row alignment (Mali/Vivante
  i.MX targets) (EDGEAI-1237).
- Zenoh sample timestamps are now attached at publish time on every
  producer path. Frame-tied topics (`rt/camera/dma`, `rt/camera/jpeg`,
  `rt/camera/h264`, tiled H.264) source-stamp from the V4L2 frame
  timestamp via `ClockOffset::to_realtime`; non-frame topics
  (`rt/camera/info`, `rt/tf_static`) stamp with current wall-clock via
  `Session::new_timestamp`. MCAP `publish_time` now reflects producer
  timing instead of falling back to recorder receive time.

### Changed

- Bumped `videostream` dependency from 2.1.4 to 2.4.0 for the
  `CameraBuffer::bytes_per_line()` accessor.

## [2.6.0] - 2026-03-19

### Changed

- Use CLOCK_REALTIME for ROS2 Header stamps instead of CLOCK_MONOTONIC,
  matching ROS2 conventions (EDGEAI-1131)
- Convert V4L2 monotonic timestamps to wall-clock time via cached
  ClockOffset for accurate ROS2 message timestamps (EDGEAI-1131)
- Migrated g2d-sys from local workspace crate to crates.io v1.2.0 (MVN2-164)
- Simplified ImageManager using high-level G2D API with automatic
  version-aware dispatch

### Fixed

- NV12 plane offsets: correctly set planes[1] for UV data and
  clear unused planes[2] (MVN2-164)
- Y2038 overflow handling for ROS2 timestamps (EDGEAI-1131)
- Proper error propagation in surface_from_frame instead of panicking (MVN2-164)
- Return proper error for unsupported pixel formats instead of
  panicking with todo!() (MVN2-164)

### Removed

- Local g2d-sys/ workspace crate (replaced by crates.io dependency)
- ImageManager::g2d_buf_fd() (g2d_buf_export_fd not available in
  crates.io g2d-sys)

## [2.5.1] - 2026-03-02

### Fixed

- Handle empty string environment variables in `camera.default` configuration
  (e.g., `CAM_INFO_PATH=""`, `CONNECT=""`, `LISTEN=""`) which caused the service
  to crash with "a value is required for '--cam-info-path'" on startup

### Changed

- Removed nightly-only options from `rustfmt.toml` so `cargo fmt` works with
  stable Rust toolchain
- Simplified Makefile format target to use `cargo fmt` directly

## [2.5.0] - 2026-02-26

### Changed

- Shortened environment variable names from `EDGEFIRST_CAMERA_*` prefix to direct names
  (e.g., `CAMERA`, `H264`, `JPEG`, `STREAM_SIZE`, `MODE`) for simpler systemd and shell configuration

### Added

- Complete `camera.default` configuration reference file for systemd EnvironmentFile usage
- Published `camera.default` as a release artifact alongside platform binaries

## [2.4.0] - 2026-01-30

### Changed

- Migrated repository from Bitbucket to GitHub (EdgeFirstAI/camera)
- Updated all documentation to reference GitHub URLs
- Renamed project to EdgeFirst Camera
- Updated videostream from 1.5.5 to 2.1.4 with V4L2 CODEC API support
  - Enables hardware encoder backend selection via `VSL_CODEC_BACKEND` env var
  - V4L2 backend provides an alternative to the Hantro backend
  - Auto-detects available backend, configurable via environment variable
- Updated edgefirst-schemas to 1.5.2 with serde_cdr support
- Updated license policy with verified MIT licenses for dma-buf and dma-heap
- Moved EPL-2.0 (Zenoh) to allowed licenses category
- CI: Switched aarch64 builds from cross-compilation to native `ubuntu-22.04-arm` runner
- CI: Added native aarch64 testing on `ubuntu-22.04-arm` runner

### Added

- Complete GitHub Actions CI/CD workflows (test, build, SBOM, release)
- GitHub issue templates (bug report, feature request, hardware compatibility)
- Pull request template with comprehensive checklist
- SBOM generation and license compliance automation
- Graceful shutdown handling for SIGTERM and SIGINT signals
  - Enables proper coverage collection during CI testing
  - Clean exit when terminated by process managers (systemd, timeout)
- CI: On-target hardware testing with `nxp-imx8mp-latest` runner
  - Tests JPEG capture, H.264 encoding, and integration tests
  - Validates real camera, G2D, and VPU hardware integration
- CI: Coverage collection from on-target hardware tests

### Fixed

- Handle EINTR (Interrupted system call) during camera read gracefully
- Improved error propagation during shutdown sequence
- License compliance: All dependencies now Apache-2.0/MIT/EPL-2.0 compatible
- Code formatting consistency across all source files

## [2.3.1] - 2025-10-14

### Fixed

- Fixed issues with 4K H.264 tile encoding (EDGEAI-717)

## [2.3.0] - 2025-09-19

### Added

- 4K H.264 camera support with automatic tiling (EDGEAI-715)
- Splits 3840x2160 video into 4× 1920x1080 tiles for hardware encoder
- Frame rate capping at 15 FPS for tiled streams

### Changed

- Updated dependencies (clippy and formatting fixes)
- G2D-based tile processing for efficient hardware acceleration

## [2.2.3] - 2025-05-21

### Changed

- Changed image dimensions to use u32 instead of i32 (EDGEAI-635)
- Removed incorrect comments in g2d-sys

### Added

- Memory-mapped image support
- G2D updates from maivin-replay integration

## [2.2.2] - 2025-05-13

### Changed

- Updated deepview/rust container with videostream installed
- Build system improvements

## [2.2.1] - 2025-05-10

### Changed

- Updated dependencies to latest versions

## [2.2.0] - 2025-02-24

### Changed

- Upgraded to Rust 1.84.1
- Bitbucket Pipelines updates

## [2.1.5] - 2025-01-25

### Fixed

- Disabled Sonar audit temporarily until upstream issues resolved (EDGEAI-428)

## [2.1.4] - 2024-11-27

### Changed

- Updates from EDGEAI-196 work

## [2.1.3] - 2024-08-30

### Changed

- Updates from RVN-291 work

## [2.1.2] - 2024-05-15

### Changed

- Use monotonic time for camera info topic publishing
- Improved timestamp consistency

## [2.1.1] - 2024-05-04

### Added

- H.264 bitrate control through environment variable
- Allows runtime configuration without recompilation

## [2.1.0] - 2024-05-03

### Changed

- Applied Clippy suggestions for code quality improvements

## [2.0.8] - 2024-03-07

### Changed

- Updates from EDGEAI-171 work

## [2.0.7] - 2024-03-05

### Changed

- Updated Cargo dependencies for latest Rust version compatibility

## [2.0.6] - 2024-03-01

### Added

- Environment variable control for JPEG streaming
- Environment variable control for H264 streaming
- Flexible runtime configuration

[Unreleased]: https://github.com/EdgeFirstAI/camera/compare/v2.12.0...HEAD
[2.12.0]: https://github.com/EdgeFirstAI/camera/compare/v2.11.0...v2.12.0
[2.11.0]: https://github.com/EdgeFirstAI/camera/compare/v2.10.1...v2.11.0
[2.10.1]: https://github.com/EdgeFirstAI/camera/compare/v2.10.0...v2.10.1
[2.10.0]: https://github.com/EdgeFirstAI/camera/compare/v2.9.1...v2.10.0
[2.9.1]: https://github.com/EdgeFirstAI/camera/compare/v2.9.0...v2.9.1
[2.9.0]: https://github.com/EdgeFirstAI/camera/compare/v2.8.0...v2.9.0
[2.8.0]: https://github.com/EdgeFirstAI/camera/compare/v2.7.0...v2.8.0
[2.7.0]: https://github.com/EdgeFirstAI/camera/compare/v2.6.1...v2.7.0
[2.6.1]: https://github.com/EdgeFirstAI/camera/compare/v2.6.0...v2.6.1
[2.6.0]: https://github.com/EdgeFirstAI/camera/compare/v2.5.1...v2.6.0
[2.5.1]: https://github.com/EdgeFirstAI/camera/compare/v2.5.0...v2.5.1
[2.5.0]: https://github.com/EdgeFirstAI/camera/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/EdgeFirstAI/camera/compare/v2.3.1...v2.4.0
[2.3.1]: https://github.com/EdgeFirstAI/camera/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/EdgeFirstAI/camera/compare/v2.2.3...v2.3.0
[2.2.3]: https://github.com/EdgeFirstAI/camera/compare/v2.2.2...v2.2.3
[2.2.2]: https://github.com/EdgeFirstAI/camera/compare/v2.2.1...v2.2.2
[2.2.1]: https://github.com/EdgeFirstAI/camera/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/EdgeFirstAI/camera/compare/v2.1.5...v2.2.0
[2.1.5]: https://github.com/EdgeFirstAI/camera/compare/v2.1.4...v2.1.5
[2.1.4]: https://github.com/EdgeFirstAI/camera/compare/2.1.3...2.1.4
[2.1.3]: https://github.com/EdgeFirstAI/camera/compare/2.1.2...2.1.3
[2.1.2]: https://github.com/EdgeFirstAI/camera/compare/2.1.1...2.1.2
[2.1.1]: https://github.com/EdgeFirstAI/camera/compare/2.1.0...2.1.1
[2.1.0]: https://github.com/EdgeFirstAI/camera/compare/2.0.8...2.1.0
[2.0.8]: https://github.com/EdgeFirstAI/camera/compare/2.0.7...2.0.8
[2.0.7]: https://github.com/EdgeFirstAI/camera/compare/2.0.6...2.0.7
[2.0.6]: https://github.com/EdgeFirstAI/camera/releases/tag/2.0.6
