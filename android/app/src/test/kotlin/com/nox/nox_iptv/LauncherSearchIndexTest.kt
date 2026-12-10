// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The launcher's search (LauncherSearchIndex.kt): folding and ranking like Dart's TitleSearch
 * (test/title_search_test.dart has the same cases), Dart's index lines, scope.json's rules.
 */
class LauncherSearchIndexTest {
    private fun matches(query: String, title: String) = SearchQuery(query).rankTitle(title) != null

    @Test
    fun foldsLikeTheAppsSearch() {
        assertEquals("tele quebec", SearchFold.fold("Télé-Québec"))
        assertEquals("spidermanhomecoming", SearchFold.key("Spider-Man: Homecoming"))
        assertEquals("elite", SearchFold.fold("Élite"))
        assertEquals("elite", SearchFold.fold("ÉLITE"))
        assertEquals("une oeuvre", SearchFold.fold("Une œuvre"))
        assertEquals("αθηνα", SearchFold.fold("Αθήνα"))
        assertEquals("dune 2021", SearchFold.fold("Dune (2021)"))
        assertEquals("", SearchFold.fold("%_--"))
    }

    @Test
    fun matchesLikeTheAppsSearch() {
        for (q in listOf("spiderman", "Spider Man", "Spider-Man", "spider—man")) {
            for (t in listOf("Spider-Man: Homecoming", "The Amazing Spider Man", "SPIDERMAN 2")) {
                assertTrue("$q / $t", matches(q, t))
            }
        }
        assertTrue(matches("starwars", "Star Wars: A New Hope"))
        assertTrue(matches("iron man", "Ironman"))
        assertTrue(matches("oeuvre", "Une œuvre"))
        assertTrue(matches("αθηνα", "Αθήνα"))
        assertTrue(matches("東京", "東京物語"))
        assertFalse(matches("东京", "東京物語"))
        assertTrue(matches("homecoming spider", "Spider-Man: Homecoming"))
        assertFalse(matches("spider batman", "Spider-Man: Homecoming"))
        for (q in listOf("", "  ", "%_--")) assertFalse(matches(q, "Anything"))
    }

    @Test
    fun ranksStartThenWordThenAnywhere() {
        val q = SearchQuery("news")
        assertEquals(0, q.rankTitle("News 24"))
        assertEquals(1, q.rankTitle("CNN News"))
        assertEquals(2, q.rankTitle("Sportsnewsline"))
        assertNull(q.rankTitle("Weather"))
        assertEquals(3, SearchQuery("bear the").rankTitle("The Bear"))
    }

    @Test
    fun readsDartsIndexLines() {
        // As LauncherSearch.indexLines writes them (test/launcher_search_test.dart).
        val lines = SearchLines(
            " espn hd\tp::espn\tESPN HD\thttp://logo/espn.png\t\n" +
                " tele quebec\tp::tele\tTélé-Québec\t\t\n" +
                " dune 2021\tp::dune\tDune (2021)\t\t2021\n" +
                " cnn espn news\tp::cnn\tCNN ESPN News\t\t\n" +
                "broken line\n"
        )
        assertEquals(4, lines.size)
        val espn = lines.find(SearchQuery("espn"), "live", "live", 10)
        assertEquals(listOf("ESPN HD", "CNN ESPN News"), espn.map { it.title })
        assertEquals("http://logo/espn.png", espn[0].image)
        assertEquals("live" to "p::espn", espn[0].target)
        assertEquals(listOf(0, 1), espn.map { it.rank })
        assertEquals("Télé-Québec", lines.find(SearchQuery("quebec"), "live", "live", 10).single().title)
        val dune = lines.find(SearchQuery("dune"), "movie", "vod", 10).single()
        assertEquals(2021, dune.year)
        assertNull(espn[0].year)
        assertEquals(1, lines.find(SearchQuery("e"), "live", "live", 1).size)
        assertTrue(lines.find(SearchQuery(""), "live", "live", 10).isEmpty())
    }

    @Test
    fun scopeKeepsHiddenLockedAndAdultOut() {
        val scope = SearchScope.parse(
            """{"v":1,"on":true,"live":true,"movies":true,"shows":false,"hub":false,
            "catalogDb":"/data/x/nox_catalog.db","playlists":["p","q"],
            "hidden":{"p":["HIDDEN"]},"locks":{"q":["VAULT"]},
            "adult":["XXX","ADULT","PORN","18+","+18"],
            "labels":{"live":"Live TV","movie":"Movies"}}"""
        )!!
        assertTrue(scope.live)
        assertTrue(scope.movies)
        assertFalse(scope.shows)
        assertEquals("/data/x/nox_catalog.db", scope.catalogDb)
        assertEquals(listOf("p", "q"), scope.playlists)
        assertTrue(scope.allows("p", "MOVIES"))
        assertFalse(scope.allows("p", "HIDDEN"))
        assertTrue(scope.allows("q", "HIDDEN"))
        assertFalse(scope.allows("q", "VAULT"))
        assertFalse(scope.allows("p", "XXX VOD"))
        assertFalse(scope.allows("p", "Adultos"))
        assertFalse(scope.allows("p", "|AR| +18"))
        assertFalse(scope.allows("r", "MOVIES"))
        assertTrue(scope.isAdult("Hot xxx night"))
        assertFalse(scope.isAdult("Dune"))
        assertEquals("Live TV", scope.label("live"))
        assertEquals("", scope.label("hub"))
    }

    @Test
    fun kidsProfileOnlyItsGroups() {
        val scope = SearchScope.parse(
            """{"v":1,"on":true,"movies":true,"playlists":["p"],"hidden":{},"locks":{},
            "allowed":{"p":["KIDS"]},"adult":[]}"""
        )!!
        assertTrue(scope.allows("p", "KIDS"))
        assertFalse(scope.allows("p", "MOVIES"))
    }

    @Test
    fun noScopeWhenOffBrokenOrAnotherVersion() {
        assertNull(SearchScope.parse("""{"v":1,"on":false}"""))
        assertNull(SearchScope.parse("""{"v":2,"on":true}"""))
        assertNull(SearchScope.parse("not json"))
    }

    @Test
    fun mergeBestFirstThenKindOrder() {
        fun hit(kind: String, title: String, rank: Int) =
            SearchHit(kind, title, null, null, kind to title, rank)
        val merged = SearchResults.merge(
            listOf(
                hit("movie", "News Movie", 0),
                hit("live", "CNN News", 1),
                hit("hub", "News Hub", 0),
                hit("live", "News 24", 0),
                hit("show", "The Newsroom", 1),
            ),
            4
        )
        assertEquals(listOf("News 24", "News Movie", "News Hub", "CNN News"), merged.map { it.title })
    }

    @Test
    fun copiesOfATitleOnce() {
        fun hit(kind: String, title: String, year: Int?) =
            SearchHit(kind, title, null, year, kind to title, 0)
        val kept = SearchResults.distinct(
            listOf(
                hit("movie", "Dune", 2021),
                hit("movie", "DUNE", 2021),
                hit("movie", "Dune", 1984),
                hit("show", "Dune", 2021),
            )
        )
        assertEquals(3, kept.size)
    }

    @Test
    fun yearFromTheDateOrTheTitle() {
        assertEquals(2021, SearchResults.yearOf("Dune", 1634601600000L))
        assertEquals(1984, SearchResults.yearOf("Dune (1984)", null))
        assertEquals(2019, SearchResults.yearOf("Movie [2019] 4K", 0L))
        assertNull(SearchResults.yearOf("Blade Runner 2049", null))
    }

    @Test
    fun onlyPublicPicturesGoOut() {
        assertEquals("https://image.tmdb.org/t/p/w500/x.jpg",
            SearchResults.safeImage("https://image.tmdb.org/t/p/w500/x.jpg"))
        assertEquals("http://provider.tv:8080/images/abc.png",
            SearchResults.safeImage("http://provider.tv:8080/images/abc.png"))
        assertNull(SearchResults.safeImage("http://user:pass@provider.tv/x.png"))
        assertNull(SearchResults.safeImage("http://jelly.local/Items/1/Images/Primary?api_key=abc"))
        assertNull(SearchResults.safeImage("http://p.tv/logo.png?username=a&password=b"))
        assertNull(SearchResults.safeImage("file:///data/data/x.png"))
        assertNull(SearchResults.safeImage("content://x/y"))
        assertNull(SearchResults.safeImage(""))
        assertNull(SearchResults.safeImage(null))
        assertNull(SearchResults.safeImage("http://p.tv/x.png?%zz=1"))
    }
}
