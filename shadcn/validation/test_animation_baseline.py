from contextlib import redirect_stdout
import io
import json
import sys
import unittest
from unittest.mock import patch

from PIL import Image, ImageDraw

from animation_baseline import (InvalidDisplayTimestamps, aligned_sheet_pixels, main, matching_sheet_text,
                                presentation_times, sheet_panel_top)


class ClippedSheetAlignmentTests(unittest.TestCase):
    def panel(self, body_top):
        frame = Image.new("RGB", (300, 600), "white")
        ink = ImageDraw.Draw(frame)
        for left, right in ((91, 119), (128, 136), (145, 155), (164, 194)):
            ink.rectangle((left, body_top, right, body_top + 12), fill="black")
        ink.rectangle((120, body_top + 188, 180, body_top + 194), fill="#aaaaaa")
        self.assertIsNone(sheet_panel_top(frame))
        return frame

    def test_body_crosses_the_reference_position(self):
        self.assertEqual(aligned_sheet_pixels(self.panel(300), [self.panel(312), self.panel(291)], 8), 0)

    def test_crossing_survives_antialiased_text_edges(self):
        def panel(body_top, edge):
            frame = self.panel(body_top)
            ink = ImageDraw.Draw(frame)
            for left, right in ((91, 119), (128, 136), (145, 155), (164, 194)):
                ink.rectangle((left, body_top, right, body_top + 12), fill=edge)
                ink.rectangle((left + 1, body_top + 1, right - 1, body_top + 11), fill="black")
            return frame

        reference = panel(300, "#6e6e6e")
        before = panel(312, "#6e6e6e")
        after = panel(291, "#767676")
        self.assertEqual(aligned_sheet_pixels(reference, [before, after], 8), 0)

    def test_body_crosses_while_panel_edge_moves_out_of_crop(self):
        reference = self.panel(300)
        before = self.panel(312)
        ImageDraw.Draw(before).rectangle((0, 0, before.width - 1, 11), fill="#aaaaaa")
        self.assertEqual(sheet_panel_top(before), 12)
        after = self.panel(291)
        self.assertEqual(aligned_sheet_pixels(reference, [before, after, self.panel(285)], 8), 0)
        self.assertEqual(
            aligned_sheet_pixels(reference, [before, after], 8),
            reference.width * reference.height,
        )

    def test_antialiasing_can_add_and_remove_ink_in_the_same_sample(self):
        reference = bytes([255] * 100 + [0] * 10)
        same_text = bytes([0] * 6 + [255] * 100 + [0] * 4)
        different_text = bytes([0] * 20 + [255] * 90)
        self.assertEqual(matching_sheet_text(reference, (300, same_text), 110), 300)
        self.assertIsNone(matching_sheet_text(reference, (300, different_text), 110))

    def test_body_must_cross_in_the_opening_direction(self):
        reference = self.panel(300)
        for poses in ((291, 312), (322, 312), (308, 308)):
            with self.subTest(poses=poses):
                samples = [self.panel(position) for position in poses]
                self.assertEqual(aligned_sheet_pixels(reference, samples, 8), reference.width * reference.height)

    def test_body_cannot_move_horizontally_or_disappear_between_samples(self):
        reference = self.panel(300)
        before = self.panel(312)
        after = self.panel(291)
        shifted = Image.new("RGB", after.size, "white")
        shifted.paste(after.crop((0, 0, after.width - 10, after.height)), (10, 0))
        blank = Image.new("RGB", after.size, "white")
        for samples in ([before, shifted], [before, blank, after]):
            self.assertEqual(aligned_sheet_pixels(reference, samples, 8), reference.width * reference.height)

    def test_changed_content_counts_after_registration(self):
        samples = [self.panel(312), self.panel(291)]
        for sample in samples:
            ImageDraw.Draw(sample).rectangle((15, 90, 85, 168), fill="red")
        self.assertGreater(aligned_sheet_pixels(self.panel(300), samples, 8), 5000)

    def test_unpaired_pixels_count_after_registration(self):
        samples = [self.panel(312), self.panel(291)]
        for sample in samples:
            # A mark away from the center leaves the panel-edge recognizer unchanged.
            ImageDraw.Draw(sample).rectangle((8, 0, 34, 3), fill="red")
        self.assertGreater(aligned_sheet_pixels(self.panel(300), samples, 8), 0)


class RecordingTimestampTests(unittest.TestCase):
    def test_ordered_and_repeated_display_times_are_preserved(self):
        frames = [{"pts_time": seconds} for seconds in ("0.016", "0.032", "0.032", "0.05")]
        with patch("animation_baseline.subprocess.check_output", return_value=json.dumps({"frames": frames})):
            self.assertEqual(presentation_times("sheet.mov"), [16000, 32000, 32000, 50000])

    def test_unusable_display_times_are_rejected(self):
        for frames, message in (
            ([{"pts_time": "0.032"}, {"pts_time": "0.016"}], "out of order"),
            ([{"pts_time": "0.016"}, {}], "must contain"),
            ([{"pts_time": "0.016"}, {"pts_time": "inf"}], "invalid display timestamp"),
        ):
            with self.subTest(frames=frames), patch("animation_baseline.subprocess.check_output",
                                                    return_value=json.dumps({"frames": frames})):
                with self.assertRaisesRegex(InvalidDisplayTimestamps, message):
                    presentation_times("sheet.mov")

    def test_timestamp_retry_is_limited_to_configured_capture_only(self):
        common = ["sheet-open", "--video", "sheet.mov", "--trigger-marker", "24", "216", "--output", "unused"]
        frames = [{"pts_time": "0.032"}, {"pts_time": "0.016"}]
        with patch("animation_baseline.subprocess.check_output", return_value=json.dumps({"frames": frames})):
            with patch.object(sys, "argv", ["audit", "swiftui-ios", *common, "--capture-only"]):
                with redirect_stdout(io.StringIO()) as output:
                    self.assertEqual(main(), 75)
                self.assertIn("out of order", output.getvalue())
            for platform, options in (
                ("swiftui-ios", ["--baselines", "unused"]),
                ("cmp-android", ["--capture-only"]),
            ):
                with self.subTest(platform=platform, options=options), patch.object(
                    sys, "argv", ["audit", platform, *common, *options]
                ):
                    with self.assertRaisesRegex(InvalidDisplayTimestamps, "out of order"):
                        main()


if __name__ == "__main__":
    unittest.main()
