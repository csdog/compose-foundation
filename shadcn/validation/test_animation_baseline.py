import unittest

from PIL import Image, ImageDraw

from animation_baseline import aligned_sheet_pixels, matching_sheet_text, sheet_panel_top


class SheetEdgeDetectionTests(unittest.TestCase):
    def test_centered_trigger_ink_is_not_the_sheet_edge(self):
        frame = Image.new("RGB", (300, 600), "#777777")
        ink = ImageDraw.Draw(frame)
        ink.rectangle((132, 150, 168, 159), fill="#3291ff")
        self.assertIsNone(sheet_panel_top(frame))

        ink.rectangle((0, 380, frame.width, frame.height), fill="white")
        self.assertEqual(sheet_panel_top(frame), 380)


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


if __name__ == "__main__":
    unittest.main()
