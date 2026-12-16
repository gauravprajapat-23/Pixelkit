"""Developer-only golden archive and strict asset inventory tests."""

from pathlib import Path
import os
import shutil
import tempfile
import unittest

from prepare_android_assets import expected_files, prepare, verify


@unittest.skipUnless(os.environ.get("PDFIUM_ARCHIVES_DIR"), "Pinned local archives required")
class PreparePdfiumAssetsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workspace = tempfile.TemporaryDirectory(prefix="pixelkit-pdfium-test-")
        cls.root = Path(cls.workspace.name)
        cls.archives = Path(os.environ["PDFIUM_ARCHIVES_DIR"])
        cls.bundle = cls.root / "packed-assets"
        prepare(cls.archives, cls.bundle)

    @classmethod
    def tearDownClass(cls):
        cls.workspace.cleanup()

    def test_verified_original_notices_and_elfs(self):
        verify(self.bundle)
        names = expected_files()
        self.assertEqual(len(names), 25)
        self.assertEqual(sum(p.startswith("jniLibs/") for p in names), 3)
        self.assertEqual(sum(p.startswith("assets/") for p in names), 22)

    def test_existing_output_is_never_replaced(self):
        with self.assertRaisesRegex(ValueError, "new output directory"):
            prepare(self.archives, self.bundle)
        verify(self.bundle)

    def test_missing_archive_does_not_create_output(self):
        target = self.root / "uncreated-missing"
        with self.assertRaisesRegex(ValueError, "Missing regular archive"):
            prepare(self.root, target)
        self.assertFalse(target.exists())

    def test_altered_archive_does_not_create_output(self):
        source = self.root / "altered"
        source.mkdir()
        shutil.copyfile(self.archives / "pdfium-android-arm64.tgz",
                        source / "pdfium-android-arm64.tgz")
        with (source / "pdfium-android-arm64.tgz").open("r+b") as file:
            magic = file.read(1)
            file.seek(0)
            file.write(bytes((magic[0] ^ 1,)))
        target = self.root / "uncreated-altered"
        with self.assertRaisesRegex(ValueError, "archive checksum mismatch"):
            prepare(source, target)
        self.assertFalse(target.exists())

    def test_extra_abi_or_asset_is_rejected(self):
        extra = self.bundle / "jniLibs/x86"
        extra.mkdir()
        try:
            with self.assertRaisesRegex(ValueError, "Unexpected PDFium asset"):
                verify(self.bundle)
        finally:
            extra.rmdir()
        verify(self.bundle)

    def test_tampered_elf_is_rejected(self):
        lib = self.bundle / "jniLibs/arm64-v8a/libpdfium.so"
        with lib.open("r+b") as file:
            kind = file.read(1)
            file.seek(0)
            file.write(bytes((kind[0] ^ 1,)))
        try:
            with self.assertRaisesRegex(ValueError, "asset checksum mismatch"):
                verify(self.bundle)
        finally:
            with lib.open("r+b") as file:
                file.write(kind)
        verify(self.bundle)

    def test_missing_notice_is_rejected(self):
        notice = self.bundle / "assets/pixelkit/pdfium-notices/chromium-8125/LICENSE"
        staged = self.root / "temporarily-held-license"
        notice.rename(staged)
        try:
            with self.assertRaisesRegex(ValueError, "Missing PDFium assets"):
                verify(self.bundle)
        finally:
            staged.rename(notice)
        verify(self.bundle)

    def test_notice_cannot_be_replaced_by_symlink(self):
        notice = self.bundle / "assets/pixelkit/pdfium-notices/chromium-8125/LICENSE"
        target = self.root / "symlink-target-license"
        notice.rename(target)
        try:
            try:
                notice.symlink_to(target)
            except (NotImplementedError, OSError) as error:
                self.skipTest(f"Symlink not supported on this host: {error}")
            with self.assertRaisesRegex(ValueError, "Symlink is not a PDFium asset"):
                verify(self.bundle)
        finally:
            if notice.is_symlink():
                notice.unlink()
            target.rename(notice)
        verify(self.bundle)


if __name__ == "__main__":
    unittest.main()
