"""Build a standalone Android fixture from the Sheet or selected screenshot registry items."""

import json
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]


def prepare(project, components, test_sources):
    project.mkdir(parents=True, exist_ok=True)
    for source in Path(__file__).with_name("jetpack-sheet").glob("*.gradle.kts"):
        shutil.copyfile(source, project / source.name)

    registry = project / "registry"
    subprocess.run([sys.executable, "shadcn/registry/build.py", "--output", str(registry)], cwd=ROOT, check=True)
    installed = {}
    for component in components:
        item = json.loads((registry / "android" / f"{component}.json").read_text())
        for source in item["files"]:
            target = project / source["target"].removeprefix("~/")
            content = source["content"]
            if target in installed and installed[target] != content:
                raise ValueError(f"Registry items disagree on the contents of {target}")
            installed[target] = content
    for target, content in installed.items():
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content)

    android_test = ROOT / "shadcn/shared/src/androidDeviceTest"
    shutil.copyfile(android_test / "AndroidManifest.xml", project / "src/main/AndroidManifest.xml")
    shutil.copytree(test_sources, project / "src/androidTest/kotlin", dirs_exist_ok=True)


if __name__ == "__main__":
    project = Path(sys.argv[1]).resolve()
    if len(sys.argv) > 2:
        prepare(project, sys.argv[2:], Path(__file__).with_name("jetpack-screenshots"))
        fixture = ROOT / "app/shared/src/commonMain/kotlin/com/toutiaoyan/compose/ui/catalog/ComponentScreenshotFixture.kt"
        shutil.copyfile(fixture, project / "src/androidTest/kotlin" / fixture.name)
    else:
        prepare(project, ["sheet"], ROOT / "shadcn/shared/src/androidDeviceTest/kotlin")
