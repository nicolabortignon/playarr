package me.tracklistme.playarr.tv.ui.discover

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.OutlinedButton
import androidx.tv.material3.Text
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import me.tracklistme.playarr.api.Account
import me.tracklistme.playarr.api.AlbumRef
import me.tracklistme.playarr.api.AlbumRequest
import me.tracklistme.playarr.api.Api
import me.tracklistme.playarr.api.Availability
import me.tracklistme.playarr.api.AvailabilityState
import me.tracklistme.playarr.api.DiscoverAlbum
import me.tracklistme.playarr.api.DiscoverResults
import me.tracklistme.playarr.api.HealthStatus
import me.tracklistme.playarr.api.RequestAccess
import me.tracklistme.playarr.api.RequestApproval
import me.tracklistme.playarr.tv.playarr
import me.tracklistme.playarr.tv.ui.common.Art
import me.tracklistme.playarr.tv.ui.common.CardWidth
import me.tracklistme.playarr.tv.ui.common.CoverCard
import me.tracklistme.playarr.tv.ui.common.Load
import me.tracklistme.playarr.tv.ui.common.Loaded
import me.tracklistme.playarr.tv.ui.common.Margins
import me.tracklistme.playarr.tv.ui.common.TextEntry
import me.tracklistme.playarr.tv.ui.common.cardRow
import me.tracklistme.playarr.tv.ui.common.rememberLoad
import me.tracklistme.playarr.tv.ui.shell.Route
import me.tracklistme.playarr.tv.ui.shell.nav
import me.tracklistme.playarr.tv.ui.theme.Palette
import me.tracklistme.playarr.tv.ui.theme.Type

/** The account listening, as the server knows it (its request access); null until it's known. */
val LocalAccount = staticCompositionLocalOf<Account?> { null }

/** The server decides whether this account can add albums. Older accounts only have a permission flag. */
internal fun wishlistAccess(account: Account?, health: HealthStatus?): RequestAccess? = when {
  account == null || !account.canRequest || health?.requests != true -> null
  health.wishlistOnly == true -> RequestAccess.Wishlist
  account.requestAccess == null -> RequestAccess.On
  account.requestAccess == RequestAccess.On || account.requestAccess == RequestAccess.Ask -> account.requestAccess
  else -> null
}

internal fun wishlistHint(access: RequestAccess?): String = when (access) {
  RequestAccess.Wishlist -> "Add albums to your wishlist on this server without starting a search or asking for approval."
  RequestAccess.Ask -> "An admin must approve each wishlist addition before the library manager can search for it."
  RequestAccess.On -> "Adding an album to your wishlist sends it to the library manager, which may search now or on its own schedule."
  else -> "Find an artist or album and see what’s in your library."
}

/** Local feedback belongs to this screen and listener. Reload private saves on each visit. */
private class Wishlist(val access: RequestAccess?, val scope: CoroutineScope) {
  val labels = mutableStateMapOf<String, String>()
}

@Composable
private fun rememberWishlist(): Wishlist {
  val app = LocalContext.current.playarr
  val account = LocalAccount.current
  val store by app.store.current.collectAsStateWithLifecycle()
  val listening = store.listening
  val health by key(listening) { rememberLoad { it.send(Api.Server.health()) } }
  val access = wishlistAccess(account, (health as? Load.Done)?.value)
  val scope = rememberCoroutineScope()
  val list = remember(listening, access) { Wishlist(access, scope) }
  LaunchedEffect(list) {
    if (access != RequestAccess.Wishlist && access != RequestAccess.Ask) return@LaunchedEffect
    val client = app.client() ?: return@LaunchedEffect
    runCatching { client.send(Api.Requests.list()) }.onSuccess { entries ->
      for (entry in entries) {
        if (entry.mine != false && (entry.wishlistOnly == true || entry.approval == RequestApproval.Waiting)) {
          list.labels.putIfAbsent(entry.mbid, wishlistStatus(entry))
        }
      }
    }
  }
  return list
}

private val pagePadding = PaddingValues(start = Margins.Horizontal, end = Margins.Horizontal, top = Margins.Vertical, bottom = 48.dp)

/**
 * Discover on the TV, as on the phone: find any artist or album (MusicBrainz, through the server), see what the
 * library has of it and add missing albums to the wishlist where allowed.
 */
@Composable
fun DiscoverScreen() {
  var query by rememberSaveable { mutableStateOf("") }
  var results by remember { mutableStateOf<DiscoverResults?>(null) }
  var error by remember { mutableStateOf<String?>(null) }
  val app = LocalContext.current.playarr
  val nav = nav()
  val wishlist = rememberWishlist()
  val focus = remember { FocusRequester() }
  LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
  LaunchedEffect(query) {
    if (query.isBlank()) return@LaunchedEffect
    delay(400)
    val client = app.client() ?: return@LaunchedEffect
    runCatching { client.send(Api.Discover.search(query.trim())) }.onSuccess { results = it; error = null }.onFailure { error = it.message }
  }
  LazyColumn(Modifier.fillMaxSize(), contentPadding = pagePadding) {
    item(key = "head") {
      Text("Discover", style = Type.pageTitle)
      Spacer(Modifier.height(12.dp))
      Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        TextEntry(query, { query = it }, "Any artist or album", Modifier.weight(1f), focus)
        if (wishlist.access != null) OutlinedButton(onClick = { nav.go(Route.Requests) }) { Text("Wishlist", style = Type.label) }
      }
      error?.let { Text(it, style = Type.small.copy(color = Palette.danger), modifier = Modifier.padding(top = 8.dp)) }
      if (results == null || wishlist.access != null) {
        Text(wishlistHint(wishlist.access), style = Type.small, modifier = Modifier.padding(top = 16.dp))
      }
    }
    val found = results ?: return@LazyColumn
    cardRow("Artists", found.artists, key = { "a${it.mbid}" }) { artist ->
      CoverCard(artist.name, artist.disambiguation ?: artist.genres.firstOrNull(), artist.imageUrl, round = true) { nav.go(Route.DiscoverArtist(artist.mbid, artist.name)) }
    }
    cardRow("Albums", found.albums, key = { "b${it.mbid}" }) { album -> AlbumCard(album, wishlist) }
  }
}

@Composable
fun DiscoverArtistScreen(mbid: String, name: String) {
  val load by rememberLoad(mbid) { it.send(Api.Discover.artist(mbid)) }
  val wishlist = rememberWishlist()
  val nav = nav()
  val artist = (load as? Load.Done)?.value
  LazyVerticalGrid(
    GridCells.Adaptive(CardWidth.Cover),
    contentPadding = pagePadding,
    horizontalArrangement = Arrangement.spacedBy(24.dp),
    verticalArrangement = Arrangement.spacedBy(24.dp),
    modifier = Modifier.fillMaxSize(),
  ) {
    item(key = "head", span = { GridItemSpan(maxLineSpan) }) {
      Column {
        Row(verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(32.dp)) {
          Art(artist?.imageUrl, 180.dp, null, Modifier.size(180.dp), CircleShape)
          Column {
            Text("ARTIST", style = Type.kicker)
            Text(name, style = Type.pageTitle)
            artist?.genres?.takeIf { it.isNotEmpty() }?.let { Text(it.take(4).joinToString(" · "), style = Type.meta) }
            artist?.artistId?.let { id ->
              Spacer(Modifier.height(12.dp))
              OutlinedButton(onClick = { nav.go(Route.Artist(id)) }) { Text("In your library", style = Type.label) }
            }
          }
        }
        Spacer(Modifier.height(8.dp))
        if (wishlist.access != null) Text(wishlistHint(wishlist.access), style = Type.small)
        if (load !is Load.Done) Loaded(load) {}
        artist?.discographyError?.let { Text(it, style = Type.small.copy(color = Palette.danger)) }
      }
    }
    items(artist?.albums.orEmpty(), key = { it.mbid }) { album -> AlbumCard(album, wishlist) }
  }
}

/** OK opens an album in the library or saves a missing one, with the behavior explained above the cards. */
@Composable
private fun AlbumCard(album: DiscoverAlbum, wishlist: Wishlist) {
  val app = LocalContext.current.playarr
  val nav = nav()
  val inLibrary = album.availability.albumId
  val canAdd = inLibrary == null && wishlist.access != null && album.availability.state == AvailabilityState.None
  val status = if (canAdd) wishlist.labels[album.mbid] ?: "Add to wishlist" else availabilityLabel(album.availability)
  // Keep the action visible on a 150 dp card, even if there isn't room for the year as well.
  val subtitle = listOfNotNull(status, album.year?.toString()).joinToString(" · ")
  CoverCard(album.title, subtitle, album.coverUrl) {
    when {
      inLibrary != null -> nav.go(Route.Album(inLibrary))
      canAdd && album.mbid !in wishlist.labels -> wishlist.scope.launch {
        val client = app.client() ?: return@launch
        wishlist.labels[album.mbid] = "Adding…"
        val ref = AlbumRef(mbid = album.mbid, artistName = album.artistName, albumTitle = album.title)
        val action = if (wishlist.access == RequestAccess.Wishlist) Api.Requests.saveWish(ref) else Api.Requests.request(ref)
        runCatching { client.send(action) }
          .onSuccess { wishlist.labels[album.mbid] = wishlistStatus(it) }
          .onFailure {
            wishlist.labels[album.mbid] = "Couldn’t add"
            delay(2500)
            wishlist.labels.remove(album.mbid)
          }
      }
    }
  }
}

private fun availabilityLabel(a: Availability): String? = when (a.state) {
  AvailabilityState.Available -> "In your library"
  AvailabilityState.Partial -> "Some of it"
  AvailabilityState.Searching -> "Searching"
  AvailabilityState.Waiting -> "On wishlist"
  AvailabilityState.Downloading -> a.progress?.let { "Downloading ${(it * 100).toInt()}%" } ?: "Downloading"
  AvailabilityState.Importing -> "Importing"
  AvailabilityState.Failed -> a.message ?: "Couldn’t get it"
  else -> null
}

internal fun wishlistStatus(entry: AlbumRequest): String = when {
  entry.wishlistOnly == true -> "Saved"
  entry.approval == RequestApproval.Waiting -> "Waiting for an admin"
  entry.approval == RequestApproval.Declined -> "Declined"
  else -> availabilityLabel(entry.availability) ?: "On wishlist"
}

/** A save-only list belongs to one listener. A manager-backed list can also show an admin other listeners’ albums. */
@Composable
fun RequestsScreen() {
  val app = LocalContext.current.playarr
  val store by app.store.current.collectAsStateWithLifecycle()
  val listening = store.listening
  val load by key(listening) { rememberLoad { it.send(Api.Requests.list()) } }
  val nav = nav()
  val scope = rememberCoroutineScope()
  val removed = remember(listening) { mutableStateMapOf<String, Boolean>() }
  var confirm by remember(listening) { mutableStateOf<String?>(null) }
  var removing by remember(listening) { mutableStateOf<String?>(null) }
  var error by remember(listening) { mutableStateOf<String?>(null) }
  val requests = (load as? Load.Done)?.value.orEmpty().filterNot { it.mbid in removed }
  LazyColumn(Modifier.fillMaxSize(), contentPadding = pagePadding) {
    item {
      Text("Wishlist", style = Type.pageTitle)
      Spacer(Modifier.height(16.dp))
      Loaded(load) {
        if (requests.isEmpty()) Text("Your wishlist is empty. Find an album in Discover and choose Add to wishlist.", style = Type.small)
      }
      error?.let { Text(it, style = Type.small.copy(color = Palette.danger)) }
    }
    items(requests, key = { it.mbid }) { r ->
      val personal = r.wishlistOnly == true
      ListItem(
        selected = false,
        modifier = Modifier.onFocusChanged { if (!it.hasFocus && confirm == r.mbid) confirm = null },
        onClick = {
          when {
            !personal -> r.availability.albumId?.let { nav.go(Route.Album(it)) }
            removing != null -> Unit
            confirm != r.mbid -> confirm = r.mbid
            else -> scope.launch {
              val client = app.client() ?: return@launch
              removing = r.mbid
              confirm = null
              error = null
              runCatching { client.send(Api.Requests.removeWish(r.mbid)) }
                .onSuccess { removed[r.mbid] = true }
                .onFailure { error = it.message ?: "Couldn’t remove the album" }
              removing = null
            }
          }
        },
        headlineContent = { Text(r.title, style = Type.rowTitle) },
        supportingContent = {
          val others = r.askedBy?.takeIf { it.isNotEmpty() }?.joinToString()?.let { "added by $it" }
          Text(listOfNotNull(r.artistName, others).joinToString(" · "), style = Type.rowDetail)
        },
        leadingContent = { Art(r.coverUrl, 56.dp, null, Modifier.size(56.dp)) },
        trailingContent = {
          val status = when {
            removing == r.mbid -> "Removing…"
            confirm == r.mbid -> "Press OK again to remove"
            personal -> "Saved · OK to remove"
            else -> wishlistStatus(r)
          }
          Text(status, style = Type.meta)
        },
        colors = ListItemDefaults.colors(containerColor = Palette.ink900),
      )
    }
  }
}
