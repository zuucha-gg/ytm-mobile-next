package app.ytmdesk.android.account

private val sessionCookieNames = setOf("SAPISID", "__Secure-1PAPISID", "__Secure-3PAPISID")
private val googleRegionalHostPattern =
    Regex("""^(?:[a-z0-9-]+\.)*google\.(?:com?\.[a-z]{2}|[a-z]{2})$""")
private val allowedExactOrSubdomains = setOf(
    "google.com",
    "youtube.com",
    "youtu.be",
    "gstatic.com",
    "googleusercontent.com",
    "g.co",
    "recaptcha.net",
)

internal fun hasSupportedLoginCookie(header: String): Boolean = header.split(';').any { entry ->
    val (name, value) = entry.trim().split('=', limit = 2).let { it.first() to it.getOrElse(1) { "" } }
    name in sessionCookieNames && value.isNotBlank()
}

internal fun isAllowedLoginNavigation(scheme: String?, host: String?): Boolean {
    if (!scheme.equals("https", ignoreCase = true)) return false
    val normalized = host?.trim()?.lowercase()?.trimEnd('.') ?: return false
    if (normalized.isEmpty()) return false
    if (allowedExactOrSubdomains.any { normalized == it || normalized.endsWith(".$it") }) return true
    return googleRegionalHostPattern.matches(normalized)
}

