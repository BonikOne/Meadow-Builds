"""Add Meadow's native Yandex rewarded bridge to a fresh Godot 4.8 Xcode export."""
import shutil
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
root = Path(sys.argv[1])
cpp = root / "Meadow/dummy.cpp"
swift = root / "Meadow/dummy.swift"
project = root / "Meadow.xcodeproj/project.pbxproj"
assert "dummy.swift" in project.read_text() and "dummy.cpp in Sources" in project.read_text()
hook = "void godot_apple_embedded_plugins_initialize() {"
source = cpp.read_text()
assert hook in source
if "meadow_install_rewarded" not in source:
    cpp.write_text(source.replace(hook, 'extern "C" void meadow_install_rewarded();\n' + hook + '\n\tmeadow_install_rewarded();'))
if "meadow_install_rewarded" not in swift.read_text():
    with swift.open("a") as out:
        out.write("\n" + (here / "Rewarded.swift").read_text())
shutil.copyfile(here / "Podfile", root / "Podfile")
settings = project.read_text()
settings = settings.replace('OTHER_LDFLAGS = "$(LD_CLASSIC_', 'OTHER_LDFLAGS = "$(inherited) $(LD_CLASSIC_')
project.write_text(settings)
