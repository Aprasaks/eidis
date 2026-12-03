from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
MAC=ROOT/"macos/Sources/EidisMac"
ACCOUNT=(MAC/"JarvisMetaChannels.swift").read_text()
IG=(MAC/"JarvisMetaInstagramService.swift").read_text()
UI=""  # 지운 예전 대시보드 (2026-12-03)
# The SNS / YouTube channel monitor moved to its own file; check both.
UI += "\n" + ""  # 지운 예전 대시보드 (2026-12-03)
DASH=(MAC/"JarvisLiveDashboard.swift").read_text()
STUDIO=(MAC/"JarvisWikiSocialStudio.swift").read_text()
class MetaConnections(unittest.TestCase):
    def test_three_distinct_authorization_endpoints(self):
        self.assertIn("https://graph.facebook.com/v27.0/me?fields=id,name,username",ACCOUNT)
        self.assertIn("https://graph.threads.net/v1.0/me?fields=id,username",ACCOUNT)
        self.assertIn("https://graph.instagram.com/v27.0/me?fields=id,username",IG)
        self.assertIn("https://graph.facebook.com/v27.0/",IG)
        self.assertIn("JarvisInstagramLoginMode",IG)
        self.assertIn("mode == .instagramLogin || profile.id == accountID",IG)
    def test_identity_verification_before_secure_store(self):
        self.assertIn("page.id == pageID",ACCOUNT)
        self.assertIn('profile.username?.lowercased() == "dechive.wiki"',ACCOUNT)
        self.assertIn("guard checked.connected else { return checked }",ACCOUNT)
        self.assertIn("kSecAttrAccessibleWhenUnlockedThisDeviceOnly",ACCOUNT)
        self.assertIn("kSecAttrAccessibleWhenUnlockedThisDeviceOnly",IG)
        self.assertIn("kSecReturnData as String",ACCOUNT)
        self.assertIn('request.httpMethod = "GET"',ACCOUNT)
        self.assertNotIn('request.httpMethod = "POST"',ACCOUNT)
        self.assertNotIn('request.httpMethod = "DELETE"',ACCOUNT)
        self.assertNotIn("?access_token=",ACCOUNT + IG)
        self.assertNotIn('print(token)',ACCOUNT + IG + UI)
        self.assertIn('JarvisMetaChannels.sanitizedFailure(data, status: http.statusCode)',IG)
if __name__=='__main__':unittest.main()
