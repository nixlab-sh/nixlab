# Joins Markdown's soft-wrapped lines into one line per paragraph or list
# item, for a GitHub release body: GitHub renders every newline there as a
# line break, so notes wrapped at ~70 columns come out as a narrow, ragged
# column. Headings, list items, tables, quotes and fenced code keep their
# own lines; a list item's wrapped continuation (indented) joins its item.
#
#   python3 tools/ci/unwrap-notes.py < notes.md > release-notes.md
import re
import sys

block_start = re.compile(r"\s*([-*+] |\d+[.)] |#|\||>|```)")
out, fence = [], False
for line in sys.stdin.read().splitlines():
    if line.lstrip().startswith("```"):
        fence = not fence
        out.append(line)
        continue
    if (
        not fence
        and out
        and out[-1].strip()
        and not out[-1].lstrip().startswith(("#", "|", "```"))
        and line.strip()
        and not block_start.match(line)
    ):
        prev = out[-1].rstrip()
        # A word broken at its hyphen ("catalog-" + "entries") stays one word.
        joiner = "" if re.search(r"\w-$", prev) else " "
        out[-1] = prev + joiner + line.strip()
    else:
        out.append(line)
print("\n".join(out))
