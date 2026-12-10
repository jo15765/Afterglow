// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import android.app.SearchManager
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Binder
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.BaseColumns
import android.util.Log
import java.io.File

/**
 * Settings > Interface > Search from the TV home screen: VesperTV's own live channels, movies, shows
 * and Media Hub titles in the TV launcher's search (Android TV's global search: res/xml/searchable.xml,
 * `includeInGlobalSearch`). The launcher asks while VesperTV is in the background or not running at
 * all, so everything comes from disk, never from the app's UI: Dart's index
 * (lib/services/launcher_search.dart, files in `files/launcher_search/`) and the catalog database
 * (movies / shows, read through its own connection, WAL like the app's). Only what the viewer in use
 * sees: Dart writes what may go out (hidden, PIN-locked and adult groups never do; a kids profile
 * only its own groups).
 *
 * A result opens MainActivity with vespertv://launcher/find?t=<live|vod|series|hub>&id= (k= for
 * Media Hub): LauncherChannels.onIntent hands it to Dart, which looks the title up again for the
 * viewer in use before opening it.
 *
 * Read by the system's search app only (it holds GLOBAL_SEARCH), adb's shell, and the app itself:
 * other apps on the box can't list the viewer's titles.
 */
class LauncherSearchProvider : ContentProvider() {
    companion object {
        private const val TAG = "VesperSearch"
        const val DIR = "launcher_search"

        /** Results in all, and of each kind. */
        private const val MAX_RESULTS = 30
        private const val PER_KIND = 12

        /** Catalog rows matched before ranking and the viewer's filters. */
        private const val CATALOG_CANDIDATES = 300

        /** The index is let go after this long without a search. */
        private const val IDLE_MS = 3 * 60 * 1000L

        private const val SHELL_UID = 2000

        private val COLUMNS = arrayOf(
            BaseColumns._ID,
            SearchManager.SUGGEST_COLUMN_TEXT_1,
            SearchManager.SUGGEST_COLUMN_TEXT_2,
            SearchManager.SUGGEST_COLUMN_RESULT_CARD_IMAGE,
            SearchManager.SUGGEST_COLUMN_CONTENT_TYPE,
            SearchManager.SUGGEST_COLUMN_IS_LIVE,
            SearchManager.SUGGEST_COLUMN_PRODUCTION_YEAR,
            SearchManager.SUGGEST_COLUMN_DURATION,
            SearchManager.SUGGEST_COLUMN_INTENT_ACTION,
            SearchManager.SUGGEST_COLUMN_INTENT_DATA,
            SearchManager.SUGGEST_COLUMN_SHORTCUT_ID,
        )
    }

    private class Loaded<T>(val stamp: Long, val length: Long, val value: T)

    private val lock = Any()
    private var scope: Loaded<SearchScope?>? = null
    private var live: Loaded<SearchLines>? = null
    private var hub: Loaded<SearchLines>? = null
    private var db: SQLiteDatabase? = null
    private var dbPath: String? = null
    private var lastUse = 0L
    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val dropIfIdle = Runnable {
        synchronized(lock) {
            if (System.currentTimeMillis() - lastUse < IDLE_MS) return@Runnable
            live = null
            hub = null
            scope = null
            try {
                db?.close()
            } catch (_: Exception) {
            }
            db = null
        }
    }

    override fun onCreate() = true

    override fun getType(uri: Uri): String = SearchManager.SUGGEST_MIME_TYPE

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? {
        if (!callerAllowed()) {
            Log.w(TAG, "search refused for uid ${Binder.getCallingUid()}")
            return null
        }
        val cursor = MatrixCursor(COLUMNS)
        if (uri.pathSegments.firstOrNull() != SearchManager.SUGGEST_URI_PATH_QUERY) return cursor
        // " ?" in searchable.xml: the text comes as the selection's argument; older callers put it
        // last in the path.
        val text = selectionArgs?.firstOrNull()
            ?: uri.pathSegments.getOrNull(1)
            ?: return cursor
        val limit = uri.getQueryParameter(SearchManager.SUGGEST_PARAMETER_LIMIT)?.toIntOrNull()
            ?.coerceIn(1, MAX_RESULTS) ?: MAX_RESULTS
        val started = System.currentTimeMillis()
        val hits = try {
            search(text, limit)
        } catch (e: Exception) {
            Log.w(TAG, "search failed", e)
            emptyList()
        }
        val ctx = context ?: return cursor
        val scheme = AppLinks.scheme(ctx)
        val labels = synchronized(lock) { scope?.value }
        // Android TV's guide calls the year and the length required: a title without a known year
        // (live channels, most playlists' films) gets this year there, never in the text shown.
        val thisYear = java.util.Calendar.getInstance().get(java.util.Calendar.YEAR)
        hits.forEachIndexed { i, h ->
            val link = Uri.Builder().scheme(scheme).authority("launcher").path("find")
                .appendQueryParameter("t", h.target.first)
                .appendQueryParameter(if (h.target.first == "hub") "k" else "id", h.target.second)
                .build()
            val label = labels?.label(h.kind) ?: ""
            cursor.addRow(
                arrayOf<Any?>(
                    i,
                    h.title,
                    if (h.year != null && h.kind != "live") "$label · ${h.year}" else label,
                    h.image,
                    if (h.kind == "live") "video/mp2t" else "video/mp4",
                    if (h.kind == "live") 1 else 0,
                    h.year ?: thisYear,
                    0,
                    Intent.ACTION_VIEW,
                    link.toString(),
                    SearchManager.SUGGEST_NEVER_MAKE_SHORTCUT,
                )
            )
        }
        // Counts and time only, never what was typed.
        Log.i(TAG, "${hits.size} result(s) in ${System.currentTimeMillis() - started} ms")
        return cursor
    }

    /** The system's search app (GLOBAL_SEARCH), adb's shell, or the app itself. */
    private fun callerAllowed(): Boolean {
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid() || uid == SHELL_UID || uid == 0) return true
        val ctx = context ?: return false
        return ctx.checkCallingPermission("android.permission.GLOBAL_SEARCH") ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun search(text: String, limit: Int): List<SearchHit> {
        val query = SearchQuery(text)
        if (query.isEmpty) return emptyList()
        val ctx = context ?: return emptyList()
        val dir = File(ctx.filesDir, DIR)
        synchronized(lock) {
            lastUse = System.currentTimeMillis()
            main.removeCallbacks(dropIfIdle)
            main.postDelayed(dropIfIdle, IDLE_MS)
            scope = load(File(dir, "scope.json"), scope) { SearchScope.parse(it) }
        }
        val filter = synchronized(lock) { scope?.value } ?: return emptyList()
        val hits = ArrayList<SearchHit>()
        if (filter.live) {
            val lines = synchronized(lock) {
                live = load(File(dir, "live.tsv"), live) { SearchLines(it) }
                live?.value
            }
            lines?.let { hits += it.find(query, "live", "live", PER_KIND) }
        }
        if (filter.movies || filter.shows) hits += catalog(filter, query)
        if (filter.hub) {
            val lines = synchronized(lock) {
                hub = load(File(dir, "hub.tsv"), hub) { SearchLines(it) }
                hub?.value
            }
            lines?.let { hits += it.find(query, "hub", "hub", PER_KIND) }
        }
        return SearchResults.merge(SearchResults.distinct(hits), limit)
    }

    /** [old] while the file is unchanged; null when it's gone. */
    private fun <T> load(file: File, old: Loaded<T>?, parse: (String) -> T): Loaded<T>? {
        if (!file.isFile) return null
        val stamp = file.lastModified()
        val length = file.length()
        if (old != null && old.stamp == stamp && old.length == length) return old
        return Loaded(stamp, length, parse(file.readText()))
    }

    private fun catalog(scope: SearchScope, query: SearchQuery): List<SearchHit> {
        val path = scope.catalogDb ?: return emptyList()
        if (scope.playlists.isEmpty()) return emptyList()
        val database = synchronized(lock) { open(path) } ?: return emptyList()
        val out = ArrayList<SearchHit>()
        try {
            if (scope.movies) {
                out += rows(
                    database, scope, query, "vod_channels", "movie", "vod",
                    "poster_url, logo_url"
                )
            }
            if (scope.shows) {
                out += rows(
                    database, scope, query, "series_items", "show", "series",
                    "poster_url, cover_url"
                )
            }
        } catch (e: Exception) {
            // The app changing its database (an import, a new version): nothing from it this time.
            Log.w(TAG, "catalog search failed: ${e.javaClass.simpleName}")
        }
        return out
    }

    private fun open(path: String): SQLiteDatabase? {
        db?.let { if (it.isOpen && dbPath == path) return it }
        try {
            db?.close()
        } catch (_: Exception) {
        }
        db = null
        if (!File(path).isFile) return null
        return try {
            // Read-write with WAL: the app's database is WAL (CatalogDatabase); a read-only or
            // non-WAL connection would try to change its journal mode or fail without the -wal
            // file. Only SELECTs run here. No collators: Android would add a table otherwise.
            SQLiteDatabase.openDatabase(
                path, null,
                SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.NO_LOCALIZED_COLLATORS or
                    SQLiteDatabase.ENABLE_WRITE_AHEAD_LOGGING
            ).also {
                db = it
                dbPath = path
            }
        } catch (e: Exception) {
            Log.w(TAG, "catalog not opened: ${e.javaClass.simpleName}")
            null
        }
    }

    private fun rows(
        database: SQLiteDatabase,
        scope: SearchScope,
        query: SearchQuery,
        table: String,
        kind: String,
        target: String,
        images: String,
    ): List<SearchHit> {
        val where = StringBuilder()
        val args = ArrayList<String>()
        for (term in query.terms) {
            where.append("search_name LIKE ? AND ")
            args += "%$term%"
        }
        where.append("playlist_id IN (")
            .append(scope.playlists.joinToString(",") { "?" })
            .append(")")
        args += scope.playlists
        args += "${query.compact}%"
        val sql = "SELECT id, playlist_id, category_name, name, release_date, $images FROM $table " +
            "WHERE $where ORDER BY CASE WHEN search_name LIKE ? THEN 0 ELSE 1 END " +
            "LIMIT $CATALOG_CANDIDATES"
        val found = ArrayList<Pair<Int, SearchHit>>()
        database.rawQuery(sql, args.toTypedArray()).use { c ->
            var order = 0
            while (c.moveToNext()) {
                val playlist = c.getString(1) ?: continue
                val category = c.getString(2) ?: ""
                val name = c.getString(3) ?: continue
                if (!scope.allows(playlist, category) || scope.isAdult(name)) continue
                val rank = query.rankTitle(name) ?: continue
                val release = if (c.isNull(4)) null else c.getLong(4)
                val image = SearchResults.safeImage(c.getString(5))
                    ?: SearchResults.safeImage(c.getString(6))
                found += order++ to SearchHit(
                    kind, name, image, SearchResults.yearOf(name, release),
                    target to (c.getString(0) ?: continue), rank
                )
            }
        }
        return SearchResults.distinct(
            found.sortedWith(compareBy({ it.second.rank }, { it.first })).map { it.second }
        ).take(PER_KIND)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? =
        throw UnsupportedOperationException("read only")

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) =
        throw UnsupportedOperationException("read only")

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ) = throw UnsupportedOperationException("read only")
}
