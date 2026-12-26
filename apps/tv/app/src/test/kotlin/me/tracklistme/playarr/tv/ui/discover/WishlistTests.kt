package me.tracklistme.playarr.tv.ui.discover

import me.tracklistme.playarr.api.Account
import me.tracklistme.playarr.api.AccountRole
import me.tracklistme.playarr.api.AlbumRequest
import me.tracklistme.playarr.api.Availability
import me.tracklistme.playarr.api.AvailabilityState
import me.tracklistme.playarr.api.HealthStatus
import me.tracklistme.playarr.api.RequestAccess
import me.tracklistme.playarr.api.RequestApproval
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WishlistTests {
  private val member = Account(id = 2, username = "sam", name = "Sam", role = AccountRole.Member, canRequest = true, sources = null, hasPassword = true)
  private val health = HealthStatus(ok = true, requests = true, media = HealthStatus.Media(source = HealthStatus.Media.Source.Local, ok = true))
  private val album = AlbumRequest(
    title = "Album", artistName = "Artist", mbid = "rg-1", requestedAt = "2026-11-10T00:00:00Z",
    availability = Availability(state = AvailabilityState.Waiting),
  )

  @Test fun saveOnlyIsIndependentOfTheLibraryManagerAndNeverSaysAnApprovalIsPending() {
    val access = wishlistAccess(member.copy(requestAccess = RequestAccess.Wishlist), health.copy(wishlistOnly = true))
    assertEquals(RequestAccess.Wishlist, access)
    assertTrue(wishlistHint(access).contains("without starting a search"))
    assertEquals("Saved", wishlistStatus(album.copy(wishlistOnly = true)))
    assertEquals("Waiting for an admin", wishlistStatus(album.copy(approval = RequestApproval.Waiting)))
  }

  @Test fun theServerAndTheAccountMustBothAllowAdditions() {
    assertNull(wishlistAccess(null, health))
    assertNull(wishlistAccess(member, null))
    assertNull(wishlistAccess(member.copy(canRequest = false), health))
    assertNull(wishlistAccess(member, health.copy(requests = false)))
    assertNull(wishlistAccess(member.copy(requestAccess = RequestAccess("future")), health))
    assertEquals(RequestAccess.On, wishlistAccess(member, health))
    assertEquals(RequestAccess.Ask, wishlistAccess(member.copy(requestAccess = RequestAccess.Ask), health))
    assertTrue(wishlistHint(RequestAccess.Ask).contains("admin must approve"))
    assertTrue(wishlistHint(RequestAccess.On).contains("library manager"))
  }

  @Test fun changedAccessNeverTurnsAPrivateSaveIntoASearch() {
    assertNull(wishlistAccess(member.copy(requestAccess = RequestAccess.Wishlist), health))
    assertEquals(RequestAccess.Wishlist, wishlistAccess(member, health.copy(wishlistOnly = true)))
  }
}
