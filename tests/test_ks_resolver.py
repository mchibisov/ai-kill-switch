import pathlib
import re
import subprocess
import unittest

KS = pathlib.Path(__file__).resolve().parent.parent / "killswitch" / "ks"


def is_fake(ip):
    src = KS.read_text()
    line = re.search(r"^is_fake_ip\(\).*$", src, re.M).group(0)
    return subprocess.run(["bash", "-c", f"{line}\nis_fake_ip '{ip}'"]).returncode == 0


class FakeDnsTests(unittest.TestCase):
    def test_fake_dns_ranges_are_rejected(self):
        for ip in ["240.0.0.30", "255.0.0.1", "198.18.0.5", "198.19.1.1", "fc00::1", "fd12::3"]:
            self.assertTrue(is_fake(ip), ip)

    def test_real_addresses_pass(self):
        for ip in ["81.173.87.58", "45.195.231.70", "198.20.0.1", "24.0.0.1", "2a01:4f8::1"]:
            self.assertFalse(is_fake(ip), ip)


if __name__ == "__main__":
    unittest.main()
