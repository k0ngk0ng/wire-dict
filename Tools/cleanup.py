import re
import shutil
import sys
from pathlib import Path


root = Path(__file__).resolve().parents[1]
build = root / ".build"
if build.is_symlink() or not (root / "Resources/Info.plist").is_file():
    sys.exit("无法确认项目目录")
generated = {"Audio.o", "ios", "WireDict Tests.app", "LibraryCheck", "dependencies.txt", "tmp", "home", "cache", "modules", "verify"}
names = sys.argv[1:] or sorted(generated)
for name in names:
    if name not in generated and not re.fullmatch(r"(ui|scale|cloud)-[0-9]+", name):
        sys.exit("未知临时文件 " + name)
    item = build / name
    if item.is_symlink():
        sys.exit("不清理链接 " + name)
    if item.is_file():
        item.unlink()
    elif item.is_dir():
        shutil.rmtree(item)
if build.is_dir() and not any(build.iterdir()):
    build.rmdir()
