import tempfile
import unittest
from pathlib import Path
from customer_release_notes import release_notes
class CustomerNotesTests(unittest.TestCase):
    def test_current_customer_notes(self):
        for platform,version in [('Windows','4.7.51'),('Windows','4.7.50'),('Android','4.7.30')]:
            body=release_notes(platform,version)
            self.assertLess(len(body),800)
            self.assertIn('- ',body)
    def test_engineering_text_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'notes.md'
            for value in ['全量448项测试通过','SHA256=abc','Build Information','Widget验证','代码字段 initialBoxes']:
                p.write_text('## Windows 1.0.0\n\n- '+value,encoding='utf-8')
                with self.assertRaises(ValueError):release_notes('Windows','1.0.0',p)
    def test_missing_version_rejected(self):
        with self.assertRaises(ValueError):release_notes('Windows','0.0.0')
if __name__=='__main__':unittest.main()
