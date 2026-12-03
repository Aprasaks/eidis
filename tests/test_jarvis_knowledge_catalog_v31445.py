from pathlib import Path
import json, unittest
ROOT=Path(__file__).resolve().parents[1]
S=ROOT/'macos/Sources/EidisMac'
C=(S/'JarvisKnowledgeCatalog.swift').read_text()
W=(S/'JarvisProjectWorkspace.swift').read_text()
A=(S/'JarvisAgentTerminalBay.swift').read_text()

class KnowledgeCatalog(unittest.TestCase):
    def test_original_catalog_order(self):
        doc=json.loads((ROOT/'docs/knowledge/knowledge-catalog.json').read_text())
        topics=doc['topics']
        self.assertEqual([t['number'] for t in topics],list(range(1,570)))
        self.assertEqual(len({t['code'] for t in topics}),569)
        self.assertEqual(len({t['category'] for t in topics}),24)
        self.assertEqual(topics[36]['code'],'K03-06')
        self.assertEqual(topics[37]['code'],'K03-07')
        self.assertEqual(topics[38]['code'],'K03-08')
        self.assertEqual(doc['continuationCode'],'K03-06')
if __name__=='__main__':unittest.main()
