#!/usr/bin/env bash
# INFO:  script for convert png to SVG while preserving transparency , useful for 3D printers.
set -Eeuo pipefail


if ! command -v magick >/dev/null 2>&1 && ! command -v convert >/dev/null 2>&1; then
    echo "ImageMagick not installed."
    exit 1
fi

if ! command -v potrace >/dev/null 2>&1; then
    echo "Potrace  not installed."
    exit 1
fi

for PNG in *.png; do
    [ -f "$PNG" ] || continue

    NAME="${PNG%.png}"
    MASK="${NAME}.pbm"
    SVG="${NAME}.svg"

    echo "Converting: $PNG -> $SVG"

    # INFO: Create a binary mask where visible pixels are black and transparent pixels are white.
    magick "$PNG" \
        -alpha extract \
        -threshold 1% \
        -negate \
        -trim +repage \
        -depth 8 \
        "$MASK"

    # INFO: Skip images with no visible pixels.
    MEAN=$(magick "$MASK" -format '%[fx:mean]' info:)

    if [ "$MEAN" = "1" ]; then
        echo "Skipping empty image: $PNG"
        rm -f "$MASK"
        continue
    fi

    # INFO: Extract the main visible RGB color.
    COLOR=$(magick "$PNG" \
        \( +clone -alpha extract -threshold 50% \) \
        -alpha off \
        -compose CopyOpacity \
        -composite \
        -background none \
        -trim +repage \
        -scale 1x1 \
        -format '%[hex:p{0,0}]' \
        info:)

    COLOR="#${COLOR:0:6}"

    echo "  Color: $COLOR"

    # INFO: Trace the visible pixels into SVG paths.
    potrace "$MASK" \
        --svg \
        --color "$COLOR" \
        --output "$SVG"

    rm -f "$MASK"

    echo "Created: $SVG"
done
