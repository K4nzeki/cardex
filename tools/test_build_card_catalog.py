import io
import sqlite3
import unittest

from PIL import Image

from build_card_catalog import add_ngrams, card_fingerprint, create_schema, normalize, normalize_number


class CardCatalogBuilderTest(unittest.TestCase):
    def test_normalizes_ocr_confusions_and_collector_numbers(self):
        self.assertEqual(normalize("Pika0hu"), "pikaohu")
        self.assertEqual(normalize_number("SVP 001"), "svp1")
        self.assertEqual(normalize_number("025/102"), "25")

    def test_fingerprint_payload_sizes_and_histogram(self):
        image = Image.new("RGB", (40, 60), (240, 32, 16))
        payload = io.BytesIO()
        image.save(payload, format="PNG")

        phash, dhash, histogram = card_fingerprint(payload.getvalue())

        self.assertEqual(len(phash), 8)
        self.assertEqual(len(dhash), 8)
        self.assertEqual(len(histogram), 24)
        self.assertTrue(all(254 <= sum(histogram[offset : offset + 8]) <= 256 for offset in (0, 8, 16)))

    def test_perceptual_hash_bit_order_matches_runtime(self):
        image = Image.new("RGB", (32, 32))
        pixels = []
        for y in range(32):
            for x in range(32):
                value = (x * 13 + y * 17 + (x * y) % 31) % 256
                pixels.append((value, value, value))
        image.putdata(pixels)
        payload = io.BytesIO()
        image.save(payload, format="PNG")

        phash, dhash, histogram = card_fingerprint(payload.getvalue())

        self.assertEqual(phash.hex(), "93481b481ebde2bc")
        self.assertEqual(dhash.hex(), "f7debdfbefde7df7")
        self.assertEqual(
            histogram.hex(),
            "1f2222201e1f1f20" * 3,
        )

    def test_catalog_schema_builds_indexed_name_grams(self):
        database = sqlite3.connect(":memory:")
        create_schema(database)
        database.execute(
            "INSERT INTO expansions VALUES (?, ?, ?, ?, ?, ?, ?)",
            ("set-1", "Set Name", "Series", "2026-12-12", 100, "", ""),
        )
        database.execute(
            "INSERT INTO cards VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            ("set-1", "Pikachu", "pikachu", "Set", "1", "1", "Rare", "{}", "", "Pokemon", '["Basic"]', 60, "set-1", "Artist", b"0" * 8, b"0" * 8, b"0" * 24),
        )
        add_ngrams(database, "set-1", "pikachu")

        self.assertGreater(database.execute("SELECT count(*) FROM card_ngrams WHERE gram='ika'").fetchone()[0], 0)
        self.assertEqual(database.execute("SELECT count(*) FROM cards").fetchone()[0], 1)
        database.close()


if __name__ == "__main__":
    unittest.main()
