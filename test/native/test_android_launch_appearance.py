"""Source geometry and resource-wiring check; not a device or APK test.

Run with: python3 -B -m unittest discover -s test/native -p 'test_android_launch_appearance.py'
"""

import math
from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET


MAIN = Path(__file__).resolve().parents[2] / "android" / "app" / "src" / "main"
RES = MAIN / "res"
ANDROID = "{http://schemas.android.com/apk/res/android}"
CANVAS = "@color/pixelkit_splash_canvas"
VIOLET = "@color/pixelkit_launcher_violet"
FOREGROUND = "@drawable/ic_pixelkit_launcher_foreground"


def resource(path):
    return ET.parse(RES / path).getroot()


def attrs(element, keys):
    return tuple(element.get(ANDROID + key) for key in keys)


def values(path, tag):
    return {item.get("name"): item.text for item in resource(path).findall(tag)}


def contrast(left, right):
    def luminance(color):
        channels = [int(color[offset : offset + 2], 16) / 255 for offset in (1, 3, 5)]
        linear = [
            level / 12.92 if level <= .04045 else ((level + .055) / 1.055) ** 2.4
            for level in channels
        ]
        return sum(level * weight for level, weight in zip(linear, (.2126, .7152, .0722)))

    lower, upper = sorted((luminance(left), luminance(right)))
    return (upper + .05) / (lower + .05)


def coordinates(paths):
    return [
        float(number)
        for part in paths
        for number in re.findall(r"-?\d+(?:\.\d+)?", part.get(ANDROID + "pathData"))
    ]


class LaunchAppearanceContract(unittest.TestCase):
    def setUp(self):
        self.legacy = resource("drawable/ic_pixelkit_dev.xml")
        self.foreground = resource("drawable/ic_pixelkit_launcher_foreground.xml")
        self.splash = resource("drawable/ic_pixelkit_system_splash.xml")
        self.day = values("values/launch_colors.xml", "color")
        self.night = values("values-night/launch_colors.xml", "color")

    def test_launcher_entry_and_legacy_vector_alias(self):
        application = ET.parse(MAIN / "AndroidManifest.xml").find("application")
        self.assertIsNotNone(application)
        self.assertEqual(application.get(ANDROID + "icon"), "@mipmap/ic_pixelkit_launcher")
        self.assertEqual(application.get(ANDROID + "label"), "PixelKit Dev")
        alias = resource("values/launch_colors.xml").find("./item[@name='ic_pixelkit_launcher']")
        self.assertIsNotNone(alias)
        self.assertEqual(alias.get("type"), "mipmap")
        self.assertEqual(alias.text, "@drawable/ic_pixelkit_dev")
        self.assertEqual(attrs(self.legacy, ("width", "height")), ("48dp", "48dp"))
        main = application.find("./activity[@android:name='.MainActivity']", {"android": ANDROID[1:-1]})
        self.assertIsNotNone(main)
        self.assertEqual(main.get(ANDROID + "theme"), "@style/LaunchTheme")
        embedding = main.find("meta-data")
        self.assertEqual(attrs(embedding, ("name", "resource")),
                         ("io.flutter.embedding.android.NormalTheme", "@style/NormalTheme"))

    def test_adaptive_layers_and_monochrome_keep_the_original_mark(self):
        for qualifier, themed in (("v26", False), ("v33", True)):
            with self.subTest(qualifier=qualifier):
                adaptive = resource(f"mipmap-anydpi-{qualifier}/ic_pixelkit_launcher.xml")
                self.assertEqual(adaptive.tag, "adaptive-icon")
                self.assertEqual(adaptive.find("background").get(ANDROID + "drawable"), VIOLET)
                self.assertEqual(adaptive.find("foreground").get(ANDROID + "drawable"), FOREGROUND)
                self.assertEqual(adaptive.find("monochrome") is not None, themed)
                if themed:
                    self.assertEqual(adaptive.find("monochrome").get(ANDROID + "drawable"), FOREGROUND)
        self.assertEqual(attrs(self.foreground, ("width", "height", "viewportWidth", "viewportHeight")),
                         ("108dp", "108dp", "108", "108"))
        original = self.legacy.findall("path")
        self.assertEqual(self.day["pixelkit_launcher_violet"], original[0].get(ANDROID + "fillColor"))
        self.assertEqual(
            [attrs(path, ("pathData", "fillColor")) for path in self.foreground.findall("./group/path")],
            [attrs(path, ("pathData", "fillColor")) for path in original[1:]],
        )

    def test_adaptive_geometry_is_inside_documented_center_safe_zone(self):
        group = self.foreground.find("group")
        sx, sy, tx, ty = map(float, attrs(group, ("scaleX", "scaleY", "translateX", "translateY")))
        bounds = coordinates(group.findall("path"))
        lower, upper = min(bounds), max(bounds)
        for scale, shift in ((sx, tx), (sy, ty)):
            start, end = lower * scale + shift, upper * scale + shift
            self.assertGreaterEqual(end - start, 48)
            self.assertLessEqual(end - start, 66)
            self.assertGreaterEqual(start, 21)
            self.assertLessEqual(end, 87)
            self.assertAlmostEqual((start + end) / 2, 54)
        # Conservative bounding-box corners also fit the 72 dp visible circle
        # (108 dp layer minus a reserved 18 dp on each side).
        self.assertLess(math.hypot(24, 24), 36)

    def test_legacy_window_and_first_flutter_frame_keep_day_night_canvas(self):
        self.assertFalse(list(RES.glob("drawable-*/launch_background.xml")))
        layers = resource("drawable/launch_background.xml").findall("item")
        self.assertEqual(len(layers), 2)
        self.assertEqual(layers[0].get(ANDROID + "drawable"), CANVAS)
        self.assertEqual(attrs(layers[1], ("drawable", "gravity", "width", "height")),
                         ("@drawable/ic_pixelkit_dev", "center", "64dp", "64dp"))
        for modes, base in (("values", "Light"), ("values-night", "Black")):
            styles = resource(f"{modes}/styles.xml")
            launch = styles.find("./style[@name='LaunchTheme']")
            normal = styles.find("./style[@name='NormalTheme']")
            self.assertEqual(launch.get("parent"), f"@android:style/Theme.{base}.NoTitleBar")
            self.assertEqual({n.get("name"): n.text for n in launch},
                             {"android:windowBackground": "@drawable/launch_background"})
            self.assertEqual(normal.get("parent"), f"@android:style/Theme.{base}.NoTitleBar")
            self.assertEqual({n.get("name"): n.text for n in normal},
                             {"android:windowBackground": CANVAS})

    def test_platform_starting_window_uses_only_static_api31_attributes(self):
        for modes, base in (("values-v31", "Light"), ("values-night-v31", "Black")):
            launch = resource(f"{modes}/styles.xml").find("./style[@name='LaunchTheme']")
            self.assertEqual(launch.get("parent"), f"@android:style/Theme.{base}.NoTitleBar")
            self.assertEqual({n.get("name"): n.text for n in launch}, {
                "android:windowBackground": CANVAS,
                "android:windowSplashScreenBackground": CANVAS,
                "android:windowSplashScreenAnimatedIcon": "@drawable/ic_pixelkit_system_splash",
            })
        self.assertEqual(attrs(self.splash, ("width", "height", "viewportWidth", "viewportHeight")),
                         ("288dp", "288dp", "108", "108"))
        group = self.splash.find("group")
        tx, ty = map(float, attrs(group, ("translateX", "translateY")))
        outline = float(group.find("path").get(ANDROID + "strokeWidth"))
        all_paths = group.findall("path")
        self.assertEqual([p.get(ANDROID + "pathData") for p in all_paths],
                         [p.get(ANDROID + "pathData") for p in self.legacy.findall("path")])
        bounds = coordinates(all_paths)
        for x in (min(bounds) - outline / 2 + tx, max(bounds) + outline / 2 + tx):
            for y in (min(bounds) - outline / 2 + ty, max(bounds) + outline / 2 + ty):
                # No-icon-background system mask: 192/288 of the viewport.
                self.assertLess(math.hypot(x - 54, y - 54), 36)

    def test_violet_mark_and_modern_tile_boundary_have_non_text_contrast(self):
        self.assertEqual(self.day["pixelkit_splash_canvas"], "#FAF8FF")
        self.assertEqual(self.night["pixelkit_splash_canvas"], "#1B1723")
        violet = self.day["pixelkit_launcher_violet"]
        for original in self.legacy.findall("path")[1:]:
            self.assertGreaterEqual(contrast(original.get(ANDROID + "fillColor"), violet), 3.0)
        self.assertGreaterEqual(contrast(violet, self.day["pixelkit_splash_canvas"]), 3.0)
        self.assertGreaterEqual(
            contrast(self.night["pixelkit_splash_outline"], self.night["pixelkit_splash_canvas"]), 3.0
        )


if __name__ == "__main__":
    unittest.main()
