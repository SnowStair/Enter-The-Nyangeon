"""构建 0.2.x 俯视试玩与 demo 对照包，复用 ABI 2 打包与完整性检查。"""
import argparse
from pathlib import Path
from build_m1 import GODOT, build as build_stage


def build(godot=GODOT, output=None, native_dir=None, build_id=None):
    return build_stage(godot, output, native_dir, build_id, stage="m2")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=GODOT)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--native-dir", type=Path)
    parser.add_argument("--build-id")
    args = parser.parse_args()
    build(args.godot, args.output, args.native_dir, args.build_id)
