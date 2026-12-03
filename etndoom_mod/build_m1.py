"""构建 0.1.0 的 PCK/物理原生库 ZIP；仅含本模组代码，不含 WAD 或本体资源。"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

SOURCE = Path(__file__).resolve().parent
REPO = SOURCE.parent
MOD_ID = "etndoom_m1"
GODOT = "D:/Creating/Godot/Godot_v4.7.2-stable_win64_console.exe"


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def run(command, log, cwd=None, timeout=240):
    result = subprocess.run([str(x) for x in command], cwd=cwd, capture_output=True,
                            text=True, encoding="utf-8", errors="replace", timeout=timeout,
                            creationflags=0x08000000 if os.name == "nt" else 0)
    Path(log).write_text(result.stdout + result.stderr, encoding="utf-8")
    if result.returncode:
        raise RuntimeError(f"命令失败，详见 {log}: {result.stdout[-2000:]} {result.stderr[-2000:]}")
    return result.stdout + result.stderr


def build(godot=GODOT, output=None, native_dir=None, build_id=None, stage="m1"):
    if stage not in ("m1", "m2"):
        raise ValueError("不支持的构建阶段")
    mod_id = f"etndoom_{stage}"
    source_files = [SOURCE / f"entry/{stage}_entry.gd", SOURCE / f"{stage}/mod.json", *sorted((SOURCE / stage).glob("*.gd"))]
    extra_licenses = []
    if stage == "m2":
        source_files.append(SOURCE / "m1/session.gd")
        source_files.extend(sorted((SOURCE / stage).glob("*.gdshader")))
        source_files.extend(sorted((SOURCE / stage).glob("*.gdshaderinc")))
        extra_licenses = [SOURCE / "vendor/IsoDoom-COPYING.txt", SOURCE / "vendor/IsoDoom-NOTICE.txt"]
    output = Path(output or SOURCE / f"build/{stage}").resolve()
    native_dir = Path(native_dir or SOURCE / "native/build/bin").resolve()
    native_workspace = native_dir.parent.parent
    output.mkdir(parents=True, exist_ok=True)
    binaries = [native_dir / "etndoom_crispy_core.dll", native_dir / "SDL2.dll", native_dir / "SDL2_mixer.dll"]
    for path in binaries:
        if not path.is_file():
            raise FileNotFoundError(f"缺少已编译内核/依赖：{path}；请先运行 build_native.py")
    identity = hashlib.sha256()
    for path in [SOURCE / "gdextension/bridge_m1.c", SOURCE / "gdextension/gdextension_interface.h", *source_files, *extra_licenses, *binaries]:
        identity.update(path.read_bytes())
    build_id = build_id or identity.hexdigest()[:20]
    if not build_id or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_" for c in build_id):
        raise ValueError("build_id 仅接受字母、数字、连字符和下划线")
    bridge = output / "etndoom_m1_bridge.dll"
    command = [shutil.which("gcc") or "gcc", "-std=c11", "-O2", "-Wall", "-Wextra", "-shared", "-static-libgcc",
               f'-DM1_BRIDGE_BUILD="{build_id}"', "-o", bridge, SOURCE / "gdextension/bridge_m1.c"]
    run(command, output / "bridge_build.log")
    native_manifest = {"schema": 1, "bridge_abi": 2, "core_abi": 2, "build_id": build_id,
                       "files": {path.name: sha256(path) for path in [bridge, *binaries]}}
    manifest = json.loads((SOURCE / f"{stage}/mod.json").read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory(prefix=f"etndoom-{stage}-pack-") as directory:
        root = Path(directory)
        source = root / "source"
        for path in source_files:
            if path.name == "mod.json":
                continue
            target = source / path.relative_to(SOURCE)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, target)
        (source / "build_identity.json").write_text(json.dumps(native_manifest, indent=2), encoding="utf-8")
        (root / "project.godot").write_text("config_version=5\n", encoding="utf-8")
        shutil.copy2(REPO / "mod_sdk/pack_mod.gd", root / "pack_mod.gd")
        pck = output / f"{mod_id}.pck"
        pack_command = [godot, "--headless", "--path", root, "--script", "res://pack_mod.gd", "--",
                        "--mod-source=" + source.as_posix(), "--out=" + pck.as_posix(), "--mod-id=" + mod_id]
        text = run(pack_command, output / "pck_build.log")
        if "ERROR:" in text or not pck.is_file():
            raise RuntimeError("PCK 构建失败：" + str(output / "pck_build.log"))
        archive = output / f"{mod_id}.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as pack:
            pack.writestr("mod.json", json.dumps(manifest, ensure_ascii=False, indent=2))
            pack.write(pck, pck.name)
            pack.writestr("native/manifest.json", json.dumps(native_manifest, indent=2))
            for path in [bridge, *binaries]:
                pack.write(path, "native/" + path.name)
            for path in sorted((SOURCE / "native/licenses").glob("*")):
                if path.is_file():
                    pack.write(path, "licenses/" + path.name)
            for path, name in [(native_workspace / "dependencies/SDL2-2.32.10/LICENSE.txt", "SDL2-LICENSE.txt"),
                               (native_workspace / "core_source/COPYING.md", "Crispy-COPYING.md"),
                               (SOURCE / "vendor/SDL2_mixer-LICENSE.txt", "SDL2_mixer-LICENSE.txt")]:
                if not path.is_file() and path.is_relative_to(native_workspace):
                    path = SOURCE / "native" / path.relative_to(native_workspace)
                if not path.is_file():
                    raise FileNotFoundError(f"缺少必需许可证：{path}")
                pack.write(path, "licenses/" + name)
            # Godot 提供的接口头自身含 MIT 版权及许可；随包保留原文。
            pack.write(SOURCE / "gdextension/gdextension_interface.h", "licenses/godot_gdextension_interface.h")
            for path in extra_licenses:
                pack.write(path, "licenses/" + path.name)
            pack.writestr("licenses/LOCAL_VALIDATION.txt", f"本包仅用于本地 ETNDOOM {manifest['version']} 验证。商业 WAD 不包含在内。正式组合分发授权和对应源码交付须按 ETNDOOM 许可审计完成。\n")
    compiler = subprocess.check_output([command[0], "--version"], text=True, encoding="utf-8", errors="replace")
    lock = {"schema": 1, "build_id": build_id, "native": native_manifest, "compiler": compiler.splitlines()[0],
            "bridge_command": [str(x) for x in command], "gdextension_header_sha256": sha256(SOURCE / "gdextension/gdextension_interface.h"),
            "godot": str(godot), "godot_sha256": sha256(godot), "pck_sha256": sha256(pck), "zip_sha256": sha256(archive),
            "wad_included": False, "source_files": {str(p.relative_to(SOURCE)): sha256(p) for p in [*source_files, *extra_licenses, SOURCE / "gdextension/bridge_m1.c"]}}
    (output / "build_lock.json").write_text(json.dumps(lock, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"ETNDOOM {manifest['version']} 构建成功：{archive}，build_id={build_id}")
    return archive


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=GODOT)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--native-dir", type=Path)
    parser.add_argument("--build-id", help="用于 A/B 更新探针的显式构建标识")
    args = parser.parse_args()
    build(args.godot, args.output, args.native_dir, args.build_id)
