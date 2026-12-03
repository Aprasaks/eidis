from pathlib import Path
import unittest
R=Path(__file__).resolve().parents[1]
S=R/'macos/Sources/EidisMac'
A=(S/'JarvisAgentTerminalBay.swift').read_text()
P=(S/'JarvisKnowledgeNightPolicy.swift').read_text()
V=""  # 지운 예전 대시보드 (2026-12-03)
W=(S/'JarvisProjectWorkspace.swift').read_text()
class KnowledgeNight(unittest.TestCase):
    def test_inventory_and_bounded_loop(self):
        self.assertIn('documents.allSatisfy',P)
        self.assertIn('!occupied.contains($0.resolvedSlug)',P)
        self.assertIn('attempted.count < JarvisKnowledgeDailyBudget.limit',A)
        self.assertIn('inventory.next(in: catalog)',A)
        self.assertIn('topic: topic',A)
        self.assertIn('reusableNightPackage(for: topic)',A)
        self.assertIn('knowledgePilot?.sanityReceipt()?.slug == topic.resolvedSlug',A)
        self.assertIn('nightStopRequested = true',A)
if __name__=='__main__':unittest.main()
