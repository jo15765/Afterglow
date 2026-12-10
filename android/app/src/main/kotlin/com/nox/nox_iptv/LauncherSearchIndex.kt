// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/**
 * The launcher's search over VesperTV's own titles (LauncherSearchProvider.kt): what can be tested on
 * the JVM. The index is Dart's (lib/services/launcher_search.dart): `scope.json` (what may be shown),
 * `live.tsv` (the live channels the viewer sees) and `hub.tsv` (Media Hub titles), written while the
 * app runs; movies and shows are read from the catalog database. Matching folds titles the way
 * Dart's TitleSearch does (lib/utils/title_search.dart), so a title found in the app's Search is
 * found here.
 */
object SearchFold {
    private val separators = Regex("[^\\p{L}\\p{N}]+")
    private val accents = mapOf(
        'a' to "àáâãäåāăą", 'c' to "çćĉċč", 'd' to "ďđ", 'e' to "èéêëēĕėęě", 'g' to "ĝğġģ",
        'h' to "ĥħ", 'i' to "ìíîïĩīĭįı", 'j' to "ĵ", 'k' to "ķ", 'l' to "ĺļľŀł", 'n' to "ñńņň",
        'o' to "òóôõöøōŏő", 'r' to "ŕŗř", 's' to "śŝşš", 't' to "ţťŧ", 'u' to "ùúûüũūŭůűų",
        'w' to "ŵ", 'y' to "ýÿŷ", 'z' to "źżž", 'α' to "ά", 'ε' to "έ", 'η' to "ή", 'ι' to "ίϊΐ",
        'ο' to "ό", 'υ' to "ύϋΰ", 'ω' to "ώ", 'σ' to "ς",
    )
    private val replacements: Map<Char, String> = buildMap {
        for ((plain, marked) in accents) for (c in marked) put(c, plain.toString())
        put('œ', "oe")
        put('æ', "ae")
        put('ß', "ss")
    }

    /** Lower case, accents off, every run of anything but letters / digits = one space. */
    fun fold(text: String): String {
        val lower = text.lowercase(Locale.ROOT)
        if (lower.all { it.code < 128 }) {
            val out = StringBuilder(lower.length)
            var gap = false
            for (c in lower) {
                if (c in 'a'..'z' || c in '0'..'9') {
                    if (gap && out.isNotEmpty()) out.append(' ')
                    gap = false
                    out.append(c)
                } else {
                    gap = true
                }
            }
            return out.toString()
        }
        val out = StringBuilder(lower.length)
        for (c in lower) {
            if (c.code in 0x300..0x36f) continue
            val r = replacements[c]
            if (r != null) out.append(r) else out.append(c)
        }
        return separators.replace(out, " ").trim()
    }

    /** The catalog database's `search_name`: [fold] without spaces. */
    fun key(text: String): String = fold(text).replace(" ", "")
}

/** One search, ranked like TitleSearch.rankFolded: lower wins, null = no match. */
class SearchQuery(raw: String) {
    val folded = SearchFold.fold(raw)
    val compact = folded.replace(" ", "")
    private val spacedQuery = " $folded"
    val terms: List<String> = folded.split(' ').filter { it.isNotEmpty() }.distinct()
    val isEmpty get() = compact.isEmpty()

    /** [spaced] = " " + fold(title), [joined] = key(title). */
    fun rank(spaced: String, joined: String): Int? {
        if (isEmpty) return null
        if (joined.startsWith(compact)) return 0
        if (spaced.contains(spacedQuery)) return 1
        if (joined.contains(compact)) return 2
        if (terms.all { joined.contains(it) }) return 3
        return null
    }

    fun rankTitle(title: String): Int? {
        val f = SearchFold.fold(title)
        return rank(" $f", f.replace(" ", ""))
    }
}

/** What may go to the launcher, as Dart wrote it (`scope.json`). */
class SearchScope(
    val live: Boolean,
    val movies: Boolean,
    val shows: Boolean,
    val hub: Boolean,
    val catalogDb: String?,
    /** Shown playlists, in their order. */
    val playlists: List<String>,
    private val hidden: Map<String, Set<String>>,
    /** A kids profile: only these groups of each playlist. */
    private val allowed: Map<String, Set<String>>?,
    private val locks: Map<String, Set<String>>,
    private val adultWords: List<String>,
    val labels: Map<String, String>,
) {
    /** A Movies / TV Shows category of [playlistId] the viewer sees. */
    fun allows(playlistId: String, category: String): Boolean {
        if (playlistId !in playlists) return false
        if (allowed != null && allowed[playlistId]?.contains(category) != true) return false
        if (hidden[playlistId]?.contains(category) == true) return false
        if (locks[playlistId]?.contains(category) == true) return false
        return !isAdult(category)
    }

    fun label(kind: String): String = labels[kind] ?: ""

    /** A title naming adult content (the same words as the groups'). */
    fun isAdult(title: String): Boolean {
        val upper = title.uppercase(Locale.ROOT)
        return adultWords.any { upper.contains(it) }
    }

    companion object {
        const val VERSION = 1

        /** Null = no index (switched off, never written, or another version's). */
        fun parse(text: String): SearchScope? = try {
            val j = JSONObject(text)
            if (j.optInt("v") != VERSION || !j.optBoolean("on")) {
                null
            } else {
                SearchScope(
                    live = j.optBoolean("live"),
                    movies = j.optBoolean("movies"),
                    shows = j.optBoolean("shows"),
                    hub = j.optBoolean("hub"),
                    catalogDb = j.optString("catalogDb").ifEmpty { null },
                    playlists = strings(j.optJSONArray("playlists")),
                    hidden = sets(j.optJSONObject("hidden")),
                    allowed = j.optJSONObject("allowed")?.let(::sets),
                    locks = sets(j.optJSONObject("locks")),
                    adultWords = strings(j.optJSONArray("adult")).map { it.uppercase(Locale.ROOT) },
                    labels = j.optJSONObject("labels")?.let { o ->
                        o.keys().asSequence().associateWith { o.optString(it) }
                    } ?: emptyMap(),
                )
            }
        } catch (e: Exception) {
            null
        }

        private fun strings(a: JSONArray?): List<String> =
            if (a == null) emptyList() else List(a.length()) { a.optString(it) }

        private fun sets(o: JSONObject?): Map<String, Set<String>> {
            if (o == null) return emptyMap()
            return o.keys().asSequence().associateWith { strings(o.optJSONArray(it)).toSet() }
        }
    }
}

/** One result row for the launcher. [kind]: live, movie, show or hub. */
data class SearchHit(
    val kind: String,
    val title: String,
    val image: String?,
    val year: Int?,
    /** What the app opens: `t` + `id` (or `k` for a Media Hub title) of a vespertv://launcher/find link. */
    val target: Pair<String, String>,
    val rank: Int,
)

/**
 * A tab-separated index file of Dart's: one title per line, `fold \t id \t title \t image [\t year]`
 * (`fold` = " " + the folded title, as [SearchQuery.rank] wants it).
 */
class SearchLines(text: String) {
    private val spaced: Array<String>
    private val joined: Array<String>
    private val ids: Array<String>
    private val titles: Array<String>
    private val images: Array<String?>
    private val years: IntArray

    init {
        val lines = text.split('\n').filter { it.isNotEmpty() }
        val parts = lines.map { it.split('\t') }.filter { it.size >= 3 }
        spaced = Array(parts.size) { parts[it][0] }
        joined = Array(parts.size) { spaced[it].replace(" ", "") }
        ids = Array(parts.size) { parts[it][1] }
        titles = Array(parts.size) { parts[it][2] }
        images = Array(parts.size) { parts[it].getOrNull(3)?.ifEmpty { null } }
        years = IntArray(parts.size) { parts[it].getOrNull(4)?.toIntOrNull() ?: 0 }
    }

    val size get() = ids.size

    /** The best [max] matches, best first (file order among equals: Dart's playlist order). */
    fun find(query: SearchQuery, kind: String, idParam: String, max: Int): List<SearchHit> {
        if (query.isEmpty || max <= 0) return emptyList()
        // Rank 0 first, then 1..3: stop early once [max] of the best ranks are found.
        val byRank = Array(4) { ArrayList<Int>() }
        for (i in ids.indices) {
            val r = query.rank(spaced[i], joined[i]) ?: continue
            byRank[r].add(i)
            if (byRank[0].size >= max) break
        }
        val out = ArrayList<SearchHit>(max)
        for (r in 0..3) {
            for (i in byRank[r]) {
                if (out.size >= max) return out
                out.add(
                    SearchHit(
                        kind, titles[i], images[i], years[i].takeIf { it > 0 }, idParam to ids[i], r
                    )
                )
            }
        }
        return out
    }
}

object SearchResults {
    /** Kinds in the order shown among results of the same rank. */
    private val kindOrder = listOf("live", "movie", "show", "hub")

    /** Best rank first; among equals live channels, movies, shows, then Media Hub; [limit] in all. */
    fun merge(hits: List<SearchHit>, limit: Int): List<SearchHit> =
        hits.withIndex()
            .sortedWith(compareBy({ it.value.rank }, { kindOrder.indexOf(it.value.kind) }, { it.index }))
            .map { it.value }
            .take(limit)

    /** The same title once per kind (copies across playlists / categories): the first is kept. */
    fun distinct(hits: List<SearchHit>): List<SearchHit> {
        val seen = HashSet<String>()
        return hits.filter { seen.add(it.kind + "\u0000" + SearchFold.key(it.title) + "\u0000" + (it.year ?: 0)) }
    }

    /** A year from a release date (ms), else a "(2021)" in the title. */
    fun yearOf(title: String, releaseMs: Long?): Int? {
        if (releaseMs != null && releaseMs != 0L) {
            val c = java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC"))
            c.timeInMillis = releaseMs
            val y = c.get(java.util.Calendar.YEAR)
            if (y in 1888..2100) return y
        }
        val m = Regex("[(\\[]((?:19|20)\\d{2})[)\\]]").findAll(title).lastOrNull() ?: return null
        return m.groupValues[1].toInt()
    }

    private val secretKeys = setOf(
        "api_key", "apikey", "x-plex-token", "token", "access_token", "key", "username", "user",
        "password", "pass",
    )

    /**
     * Only plain public pictures go to the launcher (LauncherChannels.safeImage in Dart): a media
     * server's picture link carries its key, a playlist's can carry its login.
     */
    fun safeImage(url: String?): String? {
        if (url.isNullOrBlank()) return null
        val uri = try {
            java.net.URI(url.trim())
        } catch (e: Exception) {
            return null
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT)
        if (scheme != "http" && scheme != "https") return null
        if (!uri.rawUserInfo.isNullOrEmpty() || uri.host.isNullOrEmpty()) return null
        val query = uri.rawQuery
        if (query != null) {
            for (pair in query.split('&')) {
                val name = try {
                    java.net.URLDecoder.decode(pair.substringBefore('='), "UTF-8")
                } catch (e: Exception) {
                    return null
                }
                if (name.lowercase(Locale.ROOT) in secretKeys) return null
            }
        }
        return url.trim()
    }
}
