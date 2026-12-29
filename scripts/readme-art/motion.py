# Usage: python3 scripts/readme-art/motion.py [approval browser email guide math windows]
# Rebuilds the README's looping WebPs from the site's reel clips: 720x404, 20 fps.
# The site draws these scenes live now, so the clips are read from the last commit that had them.
# Frames go through PNG files, which carry their own size. Never slice a raw video stream by a
# hand-written size: ffmpeg's actual height can differ (scale=720:-2 gives 406 here, not 404),
# and every frame after the first then lands lower than the one before, torn in two.
import glob, os, subprocess, sys, tempfile
from PIL import Image  # pip install pillow; also needs ffmpeg
REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CLIPS = "6d06cd0~1:site/assets/video/reel-{}.mp4"
FPS = 20
for name in sys.argv[1:] or ["approval", "browser", "email", "guide", "math", "windows"]:
    with tempfile.TemporaryDirectory() as tmp:
        clip = f"{tmp}/clip.mp4"
        with open(clip, "wb") as f:
            subprocess.run(["git", "-C", REPO, "show", CLIPS.format(name)], stdout=f, check=True)
        subprocess.run(["ffmpeg", "-v", "error", "-i", clip, "-vf", f"fps={FPS},scale=720:404:flags=lanczos",
                        f"{tmp}/%04d.png"], check=True)
        frames = [Image.open(p).convert("RGB") for p in sorted(glob.glob(f"{tmp}/*.png"))]
        path = f"{REPO}/docs/assets/motion/{name}.webp"
        frames[0].save(path, save_all=True, append_images=frames[1:], duration=1000 // FPS, loop=0,
                       quality=80, method=6)
        print(f"{name}.webp", len(frames), "frames", os.path.getsize(path) // 1024, "KB")
