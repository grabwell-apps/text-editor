#!/bin/zsh
# Writes the third-party licence notices (Scintilla, Lexilla, SciTE property data, Boost.Regex, Solarized palette) to the given file.
set -euo pipefail
cd "$(dirname "$0")/.."
source "${BRANDING_FILE:-./branding.env}"
{
  print "$APP_NAME uses the following third-party software.\n"
  print "Scintilla $(cat Vendor/scintilla/version.txt 2>/dev/null) — editing component (https://www.scintilla.org)"
  print "Lexilla $(cat Vendor/lexilla/version.txt 2>/dev/null) — syntax highlighters (https://www.scintilla.org)"
  print "SciTE $(cat Vendor/scite-properties/version.txt 2>/dev/null) — language keyword lists and style meanings (https://www.scintilla.org)\n"
  print "All three are distributed under the following licence:\n"
  cat Vendor/scintilla/License.txt
  print "\n\nBoost.Regex $(sed -E "s/^boost-([0-9.]+).*/\1/" Vendor/boost-regex/version.txt 2>/dev/null) — regular expressions for Find and Replace (https://www.boost.org)\n"
  print "Distributed under the Boost Software License, Version 1.0:\n"
  cat Vendor/boost-regex/LICENSE_1_0.txt
  print "\n\nSolarized — the colour palette of the Solarized Light and Solarized Dark themes (https://ethanschoonover.com/solarized)\n"
  print "Distributed under the MIT licence:\n"
  cat Vendor/solarized/LICENSE.txt
} > "$1"
