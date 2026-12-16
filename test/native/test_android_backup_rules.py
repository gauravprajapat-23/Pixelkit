"""Source contract only: official Android Auto Backup/transfer configurations.

Run: python3 -B -m unittest discover -s test/native -p test_android_backup_rules.py
Not an Android manifest merge or backup/restore runtime test.
"""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


SOURCE = Path(__file__).resolve().parents[2] / "android" / "app" / "src"
ANDROID = "{http://schemas.android.com/apk/res/android}"
DOMAINS = {
    "root",
    "file",
    "database",
    "sharedpref",
    "external",
    "device_root",
    "device_file",
    "device_database",
    "device_sharedpref",
}


class AndroidBackupRulesContract(unittest.TestCase):
    def setUp(self):
        self.main = SOURCE / "main"
        self.app = ET.parse(self.main / "AndroidManifest.xml").getroot().find("application")
        self.assertIsNotNone(self.app)

    def rules_file(self, flag, filename):
        self.assertEqual(self.app.get(ANDROID + flag), "@xml/" + filename)
        return ET.parse(self.main / "res" / "xml" / (filename + ".xml")).getroot()

    def assert_all_domains_excluded(self, scope):
        self.assertEqual(scope.attrib, {})
        self.assertEqual(len(scope), len(DOMAINS))
        self.assertEqual({item.get("domain") for item in scope}, DOMAINS)
        for rule in scope:
            self.assertEqual(rule.tag, "exclude")
            self.assertEqual(rule.attrib, {"domain": rule.get("domain"), "path": "./"})
            self.assertEqual(len(rule), 0)

    def test_backup_disabled_and_no_custom_backup_agent(self):
        self.assertEqual(self.app.get(ANDROID + "allowBackup"), "false")
        self.assertNotIn(ANDROID + "backupAgent", self.app.attrib)

    def test_legacy_policy_explicitly_excludes_every_app_domain(self):
        legacy = self.rules_file("fullBackupContent", "pixelkit_backup_rules")
        self.assertEqual(legacy.tag, "full-backup-content")
        self.assert_all_domains_excluded(legacy)

    def test_modern_policy_explicitly_excludes_cloud_and_android_device_transfer(self):
        rules = self.rules_file("dataExtractionRules", "pixelkit_data_extraction_rules")
        self.assertEqual(rules.tag, "data-extraction-rules")
        self.assertEqual(rules.attrib, {})
        # No cross-platform handover parameters or unsupported domain/path guesses.
        self.assertEqual([section.tag for section in rules], ["cloud-backup", "device-transfer"])
        for section in rules:
            self.assert_all_domains_excluded(section)

    def test_app_source_overlays_do_not_override_backup_policy(self):
        protected = {
            ANDROID + attr
            for attr in ("allowBackup", "fullBackupContent", "dataExtractionRules", "backupAgent")
        }
        for overlay in SOURCE.glob("*/AndroidManifest.xml"):
            if overlay.parent == self.main:
                continue
            with self.subTest(overlay=overlay.parent.name):
                target = ET.parse(overlay).getroot().find("application")
                if target is not None:
                    self.assertFalse(protected.intersection(target.attrib))


if __name__ == "__main__":
    unittest.main()
