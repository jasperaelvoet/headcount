# Store text

What the App Store listing says, one folder per language, one file per field. Limits: name 30, subtitle 30,
keywords 100 (comma separated, no spaces), promotional text 170.

- `en-US`: the main listing, American spelling.
- `en-GB`: the same in British spelling, with British search words (register, pupils, coach).
- `es-MX`: English text as well, because the app is in English only. The U.S. store also searches the keywords of its
  Spanish (Mexico) listing, so this one carries the search words that did not fit in `en-US`.

Words are not repeated between name, subtitle and keywords of one language: the store combines them by itself.
Name, subtitle and keywords can only change together with a new version of the app; promotional text at any time.

    python3 push.py 1.0.1      # creates the version if needed and writes every field; submits nothing
