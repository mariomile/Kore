#!/usr/bin/env python3
"""The CI vault plus what a real Daily carries: a shared X post (avatar and
attached image in assets/), a link card, an image, and "On this day"
history (last year's daily, notes made today and a year ago). Synthetic
content only. Usage: make-daily-vault.py <root>"""
import datetime, os, subprocess, sys
from PIL import Image, ImageDraw

root = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable, os.path.join(here, "..", "ci", "make-vault.py"), root], check=True, stdout=subprocess.DEVNULL)
today = datetime.date.today()
iso = today.isoformat()
last_year = today.replace(year=today.year - 1)

os.makedirs(f"{root}/assets", exist_ok=True)
avatar = Image.new("RGB", (200, 200), (214, 160, 120))
ImageDraw.Draw(avatar).ellipse((50, 30, 150, 130), fill=(120, 80, 60))
avatar.save(f"{root}/assets/x-avatar-ada.jpg")
shot = Image.new("RGB", (1200, 260), (22, 27, 45))
d = ImageDraw.Draw(shot)
d.rectangle((40, 40, 1160, 220), outline=(120, 130, 170), width=3)
d.line((40, 130, 1160, 130), fill=(120, 130, 170), width=3)
d.line((700, 40, 700, 220), fill=(120, 130, 170), width=3)
shot.save(f"{root}/assets/x-1999-1.png")
Image.new("RGB", (800, 400), (90, 140, 110)).save(f"{root}/assets/garden.jpg")

post = (
    f"- ![|40](assets/x-avatar-ada.jpg) **Ada Lovelace** [@ada](https://x.com/ada) "
    f"[8 Dec 2026](https://x.com/ada/status/1999) [[X posts]]\n\n"
    "  > If you run many agents on a Mac, keep Spotlight out of your code folder.\n"
    "  >\n"
    "  > The difference is staggering (see screenshot).\n"
    "  >\n"
    "  > ![](assets/x-1999-1.png)\n"
)
daily = (
    "## Morning\nCoffee with [[Ada Lovelace]] about [[Project Atlas]].\n\n"
    "- [ ] Send the Atlas brief to the team\n- [ ] Book the dentist\n- [x] Review the budget\n\n"
    "## [[Links]]\n\n" + post + "\n![](assets/garden.jpg)\n"
)
files = {
    f"daily/{iso}.md": daily,
    "X posts.md": "# X posts\n",
    "Links.md": "# Links\n",
    f"daily/{last_year.isoformat()}.md": "Planned the garden beds with Grace.\nOrdered the seeds.\n",
    "Meetings/Garden planning.md": f"---\ncreated: {last_year.isoformat()}\n---\n# Garden planning\n\nBeds by the south wall.\n",
    "Inbox/Atlas pricing call.md": f"---\ncreated: {iso}T10:00\n---\n# Atlas pricing call\n\nPer seat.\n",
}
for path, text in files.items():
    os.makedirs(os.path.dirname(f"{root}/{path}") or root, exist_ok=True)
    with open(f"{root}/{path}", "w") as f:
        f.write(text)
print(f"daily vault in {root}")
