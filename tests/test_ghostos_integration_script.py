import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/integrate-ghostos-apps.sh"


class GhostOSIntegrationScriptTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.android = Path(self.temp.name)
        device = self.android / "device/oneplus/larry"
        device.mkdir(parents=True)
        (device / "device.mk").write_text("# upstream larry device config\n", encoding="utf-8")
        (device / "AndroidProducts.mk").write_text(
            "PRODUCT_MAKEFILES := \\\n    $(LOCAL_DIR)/lineage_larry.mk\n",
            encoding="utf-8",
        )
        (device / "lineage_larry.mk").write_text(
            "PRODUCT_NAME := lineage_larry\nPRODUCT_DEVICE := larry\n",
            encoding="utf-8",
        )

    def tearDown(self):
        self.temp.cleanup()

    def run_script(self, device="larry"):
        env = os.environ.copy()
        env["DEVICE"] = device
        return subprocess.run(["bash", str(SCRIPT), str(self.android)], env=env, text=True, capture_output=True)

    def test_copies_app_and_installs_product_package(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.android / "packages/apps/GhostOSSecurityCenter/Android.bp").is_file())
        self.assertTrue((self.android / "packages/apps/GhostOSAuditor/Android.bp").is_file())
        self.assertTrue((self.android / "packages/apps/GhostOSPrivacyCenter/Android.bp").is_file())
        config = (self.android / "vendor/ghostos/config.mk").read_text(encoding="utf-8")
        self.assertIn("GhostOSSecurityCenter", config)
        self.assertIn("GhostOSAuditor", config)
        self.assertIn("GhostOSPrivacyCenter", config)
        device_mk = (self.android / "device/oneplus/larry/device.mk").read_text(encoding="utf-8")
        self.assertIn("inherit-product, vendor/ghostos/config.mk", device_mk)
        products = (self.android / "device/oneplus/larry/AndroidProducts.mk").read_text(encoding="utf-8")
        ghostos_product = (self.android / "device/oneplus/larry/ghostos_larry.mk").read_text(encoding="utf-8")
        self.assertIn("$(LOCAL_DIR)/ghostos_larry.mk", products)
        self.assertIn("inherit-product, device/oneplus/larry/lineage_larry.mk", ghostos_product)
        self.assertIn("PRODUCT_NAME := ghostos_larry", ghostos_product)
        self.assertIn("PRODUCT_DEVICE := larry", ghostos_product)

    def test_integration_is_idempotent(self):
        first = self.run_script()
        second = self.run_script()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(second.returncode, 0, second.stderr)
        device_mk = (self.android / "device/oneplus/larry/device.mk").read_text(encoding="utf-8")
        self.assertEqual(device_mk.count("inherit-product, vendor/ghostos/config.mk"), 1)
        products = (self.android / "device/oneplus/larry/AndroidProducts.mk").read_text(encoding="utf-8")
        self.assertEqual(products.count("$(LOCAL_DIR)/ghostos_larry.mk"), 1)


    def test_conflicting_overlay_file_is_rejected_without_overwrite(self):
        target = self.android / "packages/apps/GhostOSSecurityCenter/Android.bp"
        target.parent.mkdir(parents=True)
        target.write_text("upstream-owned-content\\n", encoding="utf-8")

        result = self.run_script()

        self.assertNotEqual(result.returncode, 0)
        self.assertIn("refusing to overwrite conflicting Android source file", result.stderr)
        self.assertEqual(target.read_text(encoding="utf-8"), "upstream-owned-content\\n")
        self.assertFalse((self.android / "vendor/ghostos/config.mk").exists())

    def test_build_selects_only_the_dedicated_ghostos_product(self):
        build_script = (ROOT / "scripts/ghostos-build.sh").read_text(encoding="utf-8")
        self.assertIn("lunch ghostos_larry-userdebug", build_script)
        self.assertNotIn('breakfast "$DEVICE"', build_script)
        self.assertIn('PRODUCT_NAME := ghostos_larry', (ROOT / "scripts/integrate-ghostos-apps.sh").read_text(encoding="utf-8"))

    def test_other_devices_fail_explicitly(self):
        result = self.run_script(device="oscaro")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("only for larry", result.stderr)


if __name__ == "__main__":
    unittest.main()
