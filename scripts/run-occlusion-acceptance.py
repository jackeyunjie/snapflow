#!/usr/bin/env python3
"""Real single-window occlusion + system audio acceptance harness (QA only).

Spawns two fixture windows from the signed SnapFlow binary itself (no AppleScript
Automation permission needed): target A and floating magenta occluder B covering
half of A. Plays looping Chinese TTS through speakers (`say` + `afplay`), records
target A via `--occlusion-record-smoke` (desktopIndependentWindow + system audio),
then verifies with ffprobe / ffmpeg / volumedetect / OCR / pixel checks.

ffmpeg/ffprobe are used ONLY by this external verification script, never by the App.
"""
import argparse
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run(cmd, timeout=30, env=None, cwd=None):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env, cwd=cwd)


def get_volume_settings():
    r = run(["osascript", "-e", "get volume settings"], timeout=8)
    return r.stdout.strip() if r.returncode == 0 else ""


def change_volume(output_volume=None, mute=None):
    cmds = []
    if output_volume is not None:
        cmds.append(["osascript", "-e", f"set volume output volume {output_volume}"])
    if mute is not None:
        flag = "with" if mute else "without"
        cmds.append(["osascript", "-e", f"set volume {flag} output muted"])
    for c in cmds:
        run(c, timeout=8)


def spawn_fixture(app_bin, *, text, name, bg, fg, frame, floating, out_file):
    env = dict(os.environ)
    env.update({
        "SNAPFLOW_FIXTURE_TEXT": text,
        "SNAPFLOW_FIXTURE_NAME": name,
        "SNAPFLOW_FIXTURE_BG": bg,
        "SNAPFLOW_FIXTURE_FG": fg,
        "SNAPFLOW_FIXTURE_FRAME": frame,
        "SNAPFLOW_FIXTURE_FLOATING": "1" if floating else "0",
    })
    out_handle = open(out_file, "w", buffering=1)
    proc = subprocess.Popen([app_bin, "--fixture-window"], stdout=out_handle, stderr=subprocess.STDOUT, env=env)
    deadline = time.time() + 10
    info = None
    while time.time() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"fixture exited early rc={proc.returncode}")
        try:
            content = Path(out_file).read_text()
        except Exception:
            content = ""
        for line in content.splitlines():
            line = line.strip()
            if line.startswith("{") and '"fixtureReady":true' in line.replace(" ", ""):
                info = json.loads(line)
                break
        if info:
            break
        time.sleep(0.15)
    if not info:
        proc.kill()
        raise RuntimeError("fixture did not become ready within 10s")
    return proc, info


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seconds", type=float, default=63)
    parser.add_argument("--outdir", required=True)
    parser.add_argument("--app-bin", default=str(ROOT / "dist/SnapFlow.app/Contents/MacOS/SnapFlow"))
    parser.add_argument("--audio", default="system")
    parser.add_argument("--size-cap", default="original")
    parser.add_argument("--target-kind", default="window", choices=["window", "area", "display"])
    args = parser.parse_args()

    app_bin = args.app_bin
    outdir = Path(args.outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    mp4_path = outdir / f"occlusion-{int(args.seconds)}s.mp4"
    mp4_path.unlink(missing_ok=True)

    ffprobe = "/opt/homebrew/bin/ffprobe"
    ffmpeg = "/opt/homebrew/bin/ffmpeg"
    has_ffmpeg = Path(ffprobe).exists() and Path(ffmpeg).exists()

    procs = []
    voice_loop_stop = outdir / "stop-voice.flag"
    voice_proc = None
    orig_vol = None

    try:
        # 1. Target window A (left-bottom anchored frame) & occluder B (covers right half)
        t_proc, t_info = spawn_fixture(
            app_bin, text="TARGET-ONLY-MARKER-9527", name="TargetWindowOcclusionA",
            bg="246,248,252", fg="20,30,60", frame="120,140,900,620", floating=False,
            out_file=outdir / "target-fixture.log"
        )
        procs.append(t_proc)
        time.sleep(1.0)
        # Ensure occluder covers right half of target and stays on top
        o_proc, o_info = spawn_fixture(
            app_bin, text="OCCLUDER-SECRET-8831", name="OccluderWindowB",
            bg="255,0,220", fg="255,255,255", frame="460,190,820,580", floating=True,
            out_file=outdir / "occluder-fixture.log"
        )
        procs.append(o_proc)
        time.sleep(1.0)
        target_wid = int(t_info["windowID"])
        print(f"Target windowID={target_wid} pid={t_info['pid']} frame={t_info['cgFrame']}")
        print(f"Occluder windowID={o_info['windowID']} pid={o_info['pid']} frame={o_info['cgFrame']}")

        # Verify occluder really overlaps target on-screen via candidate windows
        env_clean = dict(os.environ)
        wl = run([app_bin, "windows", "list", "--json"], timeout=15, env=env_clean)
        if wl.returncode == 0:
            (outdir / "windows-list.json").write_text(wl.stdout)
            print("windows list exit 0; target in candidates:", str(target_wid) in wl.stdout)

        # Desktop screenshot BEFORE/DURING recording to prove occlusion exists on screen
        screen_during = outdir / "desktop-during-recording.png"
        screen_before = outdir / "desktop-before-recording.png"
        run(["/usr/sbin/screencapture", "-x", str(screen_before)], timeout=15)

        # Voice generation & looping playback
        voice_aiff = outdir / "voice.aiff"
        run(["say", "-v", "Tingting", "-o", str(voice_aiff),
             "SnapFlow 单窗口遮挡录音测试。现在正在播放中文人声，用来验证系统声音录制与纯窗口采集。"], timeout=20)

        vol_text = get_volume_settings()
        (outdir / "volume-before.txt").write_text(vol_text)
        print("volume before:", vol_text)
        # Ensure audible output for system audio capture; restore in finally
        import re
        m = re.search(r"output volume:(\d+)", vol_text)
        orig_out_vol = int(m.group(1)) if m else 50
        orig_muted = "muted:1" in vol_text
        orig_vol = (orig_out_vol, orig_muted)
        if orig_out_vol < 35 or orig_muted:
            change_volume(output_volume=max(45, orig_out_vol), mute=False)
            time.sleep(0.5)
        print("volume for test:", get_volume_settings())

        if voice_aiff.exists():
            voice_proc = subprocess.Popen(
                ["bash", "-c", f'while [ ! -f "{voice_loop_stop}" ]; do afplay "{voice_aiff}"; sleep 0.2; done'],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )

        # Start recording for N seconds
        env = dict(os.environ)
        target_spec = f"window:{target_wid}" if args.target_kind == "window" else target_spec_for_other(args, t_info)
        env["SNAPFLOW_OCCLUSION_TARGET"] = target_spec
        env["SNAPFLOW_OCCLUSION_SECONDS"] = str(int(args.seconds))
        env["SNAPFLOW_OCCLUSION_OUT"] = str(mp4_path)
        env["SNAPFLOW_OCCLUSION_AUDIO"] = args.audio
        env["SNAPFLOW_OCCLUSION_SIZE_CAP"] = args.size_cap
        env["SNAPFLOW_OCCLUSION_CURSOR"] = "1"

        print(f"Starting real recording target={target_spec} seconds={args.seconds} audio={args.audio} sizeCap={args.size_cap}…", flush=True)
        t_start = time.time()
        rec = subprocess.run([app_bin, "--occlusion-record-smoke"], env=env, capture_output=True, text=True, timeout=args.seconds + 60)
        rec_wall = time.time() - t_start
        (outdir / "record-stdout.log").write_text(rec.stdout)
        (outdir / "record-stderr.log").write_text(rec.stderr)
        print("record exit:", rec.returncode, "wall=", round(rec_wall, 2))
        print(rec.stdout[-3000:])
        if rec.returncode != 0:
            print("record stderr:", rec.stderr[-2000:])
            raise SystemExit(2)

        # Capture desktop AFTER recording still shows occluder (proves occlusion persisted)
        run(["/usr/sbin/screencapture", "-x", str(screen_during)], timeout=15)

        # Stop voice loop promptly
        voice_loop_stop.touch()
        if voice_proc:
            try:
                voice_proc.wait(timeout=8)
            except Exception:
                voice_proc.kill()
            voice_proc = None

        # Verify media with ffprobe & volumedetect if available
        report = {"appSummary": json.loads(Path(str(mp4_path) + ".summary.json").read_text()), "recWallSeconds": rec_wall}
        if has_ffmpeg:
            pr = run([ffprobe, "-v", "error", "-show_format", "-show_streams", "-of", "json", str(mp4_path)], timeout=30)
            (outdir / "ffprobe.json").write_text(pr.stdout)
            fdata = json.loads(pr.stdout)
            vstreams = [s for s in fdata.get("streams", []) if s.get("codec_type") == "video"]
            astreams = [s for s in fdata.get("streams", []) if s.get("codec_type") == "audio"]
            vd = float(vstreams[0].get("duration") or 0) if vstreams else 0
            ad = float(astreams[0].get("duration") or 0) if astreams else 0
            report["ffprobeVideoDuration"] = vd
            report["ffprobeAudioDuration"] = ad
            report["ffprobeVideoWidth"] = int(vstreams[0].get("width", 0)) if vstreams else 0
            report["ffprobeVideoHeight"] = int(vstreams[0].get("height", 0)) if vstreams else 0
            report["ffprobeAudioCodec"] = astreams[0].get("codec_name") if astreams else None
            report["ffprobeAudioRate"] = astreams[0].get("sample_rate") if astreams else None
            report["ffprobeAudioChannels"] = astreams[0].get("channels") if astreams else None

            vr = run([ffmpeg, "-i", str(mp4_path), "-af", "volumedetect", "-f", "null", "-"], timeout=60)
            vol_lines = [l for l in vr.stderr.splitlines() if "volumedetect" in l or "mean_volume" in l or "max_volume" in l]
            report["volumedetect"] = vol_lines[-6:]
            (outdir / "volumedetect.txt").write_text("\n".join(vol_lines))

            # Extract frames at 5s (or 20%), 50%, 80% and run OCR + magenta pixel check
            dur_for_frames = max(1.0, vd)
            frame_times = [min(dur_for_frames - 0.5, max(0.5, dur_for_frames * p)) for p in (0.15, 0.5, 0.8)]
            frame_results = []
            for idx, ft in enumerate(frame_times):
                fpath = outdir / f"frame-{idx}.png"
                run([ffmpeg, "-y", "-v", "error", "-ss", f"{ft:.2f}", "-i", str(mp4_path), "-frames:v", "1", str(fpath)], timeout=30)
                magenta_frac = None
                try:
                    # Use Swift/CGImage-free Python pure PNG read via ffmpeg rawvideo for exact pixel ratio
                    raw = subprocess.run([ffmpeg, "-v", "error", "-i", str(fpath), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                                         capture_output=True, timeout=30).stdout
                    px = len(raw) // 3
                    mag = 0
                    for i in range(0, len(raw), 3 * 4):  # sample every 4th pixel for speed
                        r, g, b = raw[i], raw[i + 1], raw[i + 2]
                        if r > 210 and b > 170 and g < 60:
                            mag += 1
                    samples = max(1, (px + 3) // 4)
                    magenta_frac = mag / samples
                except Exception as e:
                    report.setdefault("pixelErrors", []).append(str(e))

                ocr_text = ""
                ocr = run([app_bin, "ocr", str(fpath), "--json"], timeout=40)
                if ocr.returncode == 0:
                    try:
                        ocr_text = json.loads(ocr.stdout)["result"]["text"]
                    except Exception:
                        ocr_text = ocr.stdout
                frame_results.append({
                    "frame": str(fpath), "time": ft,
                    "magentaPixelRatio": magenta_frac,
                    "ocrSnippet": ocr_text[:500],
                    "hasTargetMarker": "9527" in ocr_text or "TARGET" in ocr_text.upper(),
                    "hasOccluderMarker": "8831" in ocr_text or "OCCLUDER" in ocr_text.upper()
                })
            report["frames"] = frame_results

            # Acceptance checks
            summary_app = report["appSummary"]
            v_ok = abs(vd - args.seconds) < 1.5 and not summary_app.get("earlyAutoStopBeforeManualStop", True)
            a_dur_ok = len(astreams) > 0 and abs(ad - vd) < 0.5
            a_rate_ok = report.get("ffprobeAudioRate") in ("48000", 48000) and report.get("ffprobeAudioChannels") in (2, "2")
            max_vol_ok = True
            for line in report.get("volumedetect", []):
                if "max_volume:" in line:
                    try:
                        val = float(line.split("max_volume:")[1].split("dB")[0].strip())
                        max_vol_ok = val > -35.0
                    except Exception:
                        pass
            occl_ok = all(f["magentaPixelRatio"] is not None and f["magentaPixelRatio"] < 0.005 for f in frame_results)
            report["acceptance"] = {
                "videoDurationOK(<1.5s error, no early auto-stop)": v_ok,
                "audioDurationDiff<0.5s": a_dur_ok,
                "audioCodecAAC48kHz2ch": a_rate_ok and report.get("ffprobeAudioCodec") == "aac",
                "audioNonSilent(max_volume>-35dB)": max_vol_ok,
                "occluderExcluded(magentaRatio<0.5% in all frames)": occl_ok,
            }
            report["allPassed"] = all(report["acceptance"].values()) and report["appSummary"]["pass"]
        else:
            report["allPassed"] = bool(report["appSummary"]["pass"])

        (outdir / "acceptance-report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
        print("ACCEPTANCE_REPORT:", json.dumps(report.get("acceptance", report), ensure_ascii=False, indent=2))
        print("ALL_PASSED =", report["allPassed"])
        raise SystemExit(0 if report["allPassed"] else 4)

    finally:
        if voice_proc:
            voice_loop_stop.touch()
            try:
                voice_proc.kill()
            except Exception:
                pass
        if orig_vol is not None:
            try:
                change_volume(output_volume=orig_vol[0], mute=orig_vol[1])
            except Exception:
                pass
        for p in procs:
            try:
                p.kill()
            except Exception:
                pass


def target_spec_for_other(args, t_info):
    if args.target_kind == "area":
        frame = t_info["cgFrame"]
        return f"area:0:{int(frame[0])},{int(frame[1])},{int(frame[2])},{int(frame[3])}"
    return "display:main"


if __name__ == "__main__":
    main()
