package app.ytmdesk.android.account

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LoginCookiesTest {
    @Test fun recognizesTheSessionVariantsSupportedByTheYouTubeClient() {
        for (name in listOf("SAPISID", "__Secure-1PAPISID", "__Secure-3PAPISID")) {
            assertTrue(hasSupportedLoginCookie("PREF=lang; $name=session-test"))
        }
    }

    @Test fun ignoresPreferencesEmptyValuesAndLookalikes() {
        assertFalse(hasSupportedLoginCookie("PREF=lang; SAPISID= ; __Secure-1PAPISID; OTHER=SAPISID=pretend"))
    }

    @Test fun allowsRegionalGoogleAndYouTubeAuthDomains() {
        for (host in listOf(
            "accounts.google.com",
            "accounts.google.com.my",
            "www.google.com.sg",
            "accounts.google.co.jp",
            "accounts.google.de",
            "accounts.youtube.com",
            "music.youtube.com",
            "ssl.gstatic.com",
            "www.recaptcha.net",
            "g.co",
        )) {
            assertTrue("Expected allowed host: $host", isAllowedLoginNavigation("https", host))
        }
    }

    @Test fun blocksNonHttpsAndUntrustedLookalikeHosts() {
        assertFalse(isAllowedLoginNavigation("http", "accounts.google.com"))
        assertFalse(isAllowedLoginNavigation("intent", "accounts.google.com"))
        for (host in listOf(
            "",
            "evil-google.com",
            "google.com.evil.com",
            "accounts.google.evil.my",
            "youtube.com.attacker.net",
            "example.com",
        )) {
            assertFalse("Expected blocked host: $host", isAllowedLoginNavigation("https", host))
        }
    }
}

