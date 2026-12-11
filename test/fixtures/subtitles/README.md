# Golden subtitle fixtures

Byte-exact sample files for the subtitle parser tests (legacy
characterization tests and the AI Sinhala V2 parsers). The local
`.gitattributes` marks every file here `-text`, so git never rewrites line
endings or encodings on checkout. Do not re-save these files in an editor:
regenerate them byte for byte if they must change, and update the tests.

| File | Encoding | What it covers |
| --- | --- | --- |
| `utf8_bom_features.srt` | UTF-8 with BOM, CRLF | multi-line cue, full-cue `<i>`, speaker dashes (`- A` / `- B`), SDH `[DOOR SLAMS]` and `(whispering)`, lyrics `♪`, overlapping cues (12–15 s and 13–14 s), an exact duplicate pair (cues 8 and 9), partial inline tags, a last cue without an index number and with `.` millisecond separators |
| `cp1252.srt` | Windows-1252, CRLF (not valid UTF-8) | curly quotes, en/em dash, ellipsis, euro sign, bullet, accented names (`José`, `Zoë`, `François`) |
| `utf16le_bom.srt` | UTF-16LE with BOM, CRLF | ASCII text, `♪` and Sinhala `ආයුබෝවන්` |
| `utf16be_bom.srt` | UTF-16BE with BOM, CRLF | same text as the LE file |
| `webvtt_blocks.vtt` | UTF-8, LF | `WEBVTT` header text, `STYLE`, `REGION` and `NOTE` blocks, a cue identifier, cue settings (`line:10%`, `align:center`, `line:85%`), `<v>` and `<c>` spans, `mm:ss.ttt` timestamps |
| `anime_custom_format.ass` | UTF-8, CRLF | custom event `Format:` order (`Layer, Style, Name, Start, End, …`), a `Comment:` event, a comma inside dialogue text, `\N`, `\h`, full-cue `{\i1}`, karaoke `\k`/`\kf`/`\K`, a `Sign` style with `\pos`, `\an8`, a `\p1` vector drawing, colour/fade overrides and an empty event |
| `sinhala_conjuncts.srt` | UTF-8, LF | Sinhala conjuncts that need U+200D: `ශ්‍රී`, `ක්‍ර`, `වාක්‍යය`, `සත්‍යය`, `ක්‍රෝ`; kombuva vowel signs (`කෙ කේ කො කෝ කෞ`, `කොම්බුව`); one U+200C (`ත්‌ව`); one U+200B and one U+2060 that cleanup must strip |
