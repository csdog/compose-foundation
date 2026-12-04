"""Build the timetable for the optional macOS host digitizer diagnostic."""

from collections.abc import Callable
import os
from pathlib import Path


def build_timeline(screen, seed_start, seed_end, primary, secondary):
    x, y, width, height = screen
    assert x == y == 0 and height > width > 200, "Expected the full portrait UIKit viewport"

    def contact(index, identity, point, phase):
        x, y = point
        assert 0 < x < width and 0 < y < height, "Digitizer target lies outside the viewport"
        return {"index": index, "id": identity, "x": x / width, "y": y / height, "phase": phase}

    def frame(ms, *contacts):
        return {"ms": ms, "contacts": list(contacts)}

    def seed(point, phase):
        return contact(0, 101, point, phase)

    def held(phase):
        return contact(0, 102, primary, phase)

    def other(phase):
        return contact(1, 103, secondary, phase)

    assert abs(seed_start[0] - seed_end[0]) >= 100 and seed_start[1] == seed_end[1], "Expected a horizontal seed drag"
    assert primary != secondary, "The two held fingers must start at different points"
    frames = [frame(0, seed(seed_start, "down"))]
    samples = 40
    for step in range(1, samples + 1):
        fraction = step / samples
        point = (seed_start[0] + (seed_end[0] - seed_start[0]) * fraction, seed_start[1])
        frames.append(frame(330 * fraction, seed(point, "move")))
    # All three lifetimes use one clock. A held finger keeps its slot, ID and position.
    return frames + [
        frame(340, seed(seed_end, "up")),
        frame(385, held("down")),
        frame(535, held("move"), other("down")),
        frame(675, held("move"), other("up")),
        frame(840, held("up")),
    ]


class HostContacts:
    def __init__(self, executable: Path, developer: Path):
        self.executable = executable
        self.developer = developer

    @classmethod
    def build(cls, scratch: Path, output: Path, run: Callable):
        developer = Path(os.environ.get("DEVELOPER_DIR") or run(
            ["xcode-select", "-p"], output / "host-hid-developer.log", 10,
        ))
        if developer.suffix == ".app":
            developer /= "Contents/Developer"
        source = Path(__file__).resolve().parent / "host_contacts/CarouselHostContacts.m"
        executable = scratch / "carousel-host-contacts"
        run(["xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-fblocks", "-O2", "-framework", "Foundation",
             source, "-o", executable],
            output / "host-hid-build.log", 60)
        return cls(executable, developer)

    def command(self, device, timeline):
        return [self.executable, self.developer, device, timeline]
