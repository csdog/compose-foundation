# Create preview fonts

These static typefaces are derived from the Google Fonts sources at
`3e6a55cf5c3a745ae5a90fef4229e9bcb8f1352a`. Each family ships its original
license and copyright notice. Roboto Slab uses Apache 2.0. The other families
use SIL OFL 1.1.

The family labels and order follow the shadcn Create font picker at
`a3ba5d44947e53034ac124f728e20b3b5b20e53f`. The installer names beginning
with “CF Preview” identify the modified native resources. Original family
names in the picker identify their source designs.

The native faces retain Google Fonts' Latin character range, including
Latin-1, shared punctuation, and available combining marks. They include normal
400, 500, 600, and 700 weights, with only 400 for Instrument Serif as in
the reference. Other variation axes use the source defaults. Platform text
fallback handles remaining scripts or symbols. The shadcn web preview
preloads Latin; the browser can use other subsets or fallbacks.

To reproduce the resources from the repository root, install
`fonttools==4.61.1` and run `python3 scripts/generate_create_preview_fonts.py`.
The generator checks input SHA-256 values from `scripts/create_preview_fonts.json`.
Use `--source` to read an existing pinned Google Fonts checkout.
