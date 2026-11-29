package com.wolf.feelingsdiary.ui.navigation

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import com.wolf.feelingsdiary.MainActivity
import com.wolf.feelingsdiary.R
import com.wolf.feelingsdiary.data.settings.SettingsRepository
import com.wolf.feelingsdiary.data.settings.settingsDataStore
import com.wolf.feelingsdiary.testutil.resetSettings
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The onboarding end to end: real activity, ViewModel and settings store. */
@RunWith(RobolectricTestRunner::class)
// Tall screen: Home's empty hint sits below graph and legend inside the lazy list.
@Config(qualifiers = "w360dp-h1400dp")
class MainActivityOnboardingTest {
    @get:Rule
    val rule = createEmptyComposeRule()

    private val ctx = ApplicationProvider.getApplicationContext<Context>()

    private val settings = SettingsRepository(ctx.settingsDataStore)

    @Before
    fun firstStart() = resetSettings()

    @After
    fun defaults() = resetSettings()

    private fun grantNotifications() = shadowOf(ctx as Application).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)

    private fun shows(text: String) = rule.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()

    @Test
    fun firstStartShowsOnboardingAndLetsStartLeadsHome() {
        grantNotifications()
        Robolectric.buildActivity(MainActivity::class.java).setup()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.onboarding_title)) }
        rule.onNodeWithText("2").performClick()
        rule.onNodeWithText(ctx.getString(R.string.onboarding_start)).performClick()
        // The write runs on the DataStore thread; Home follows once it is done.
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.history_empty)) }
        rule.onNodeWithText(ctx.getString(R.string.onboarding_title)).assertDoesNotExist()
        val stored = runBlocking { settings.settings.first() }
        assertTrue(stored.onboardingDone)
        assertEquals(2, stored.reminders.count)
    }

    @Test
    fun recreationKeepsTheDecidedStart() {
        grantNotifications()
        val controller = Robolectric.buildActivity(MainActivity::class.java).setup()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.onboarding_title)) }
        // Rotation during the onboarding: still the onboarding, not Home.
        controller.recreate()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.onboarding_title)) }
        rule.onNodeWithText(ctx.getString(R.string.onboarding_start)).performClick()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.history_empty)) }
        // Rotation after it: the restored back stack holds only Home.
        controller.recreate()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.history_empty)) }
        rule.onNodeWithText(ctx.getString(R.string.onboarding_title)).assertDoesNotExist()
    }

    /** Reminders on, permission missing: "Let's start" shows the system dialog once, then leads Home even on a denial. */
    @Test
    fun letsStartAsksForPermissionThenLeadsHome() {
        val activity = Robolectric.buildActivity(MainActivity::class.java).setup().get()
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.onboarding_title)) }
        rule.onNodeWithText(ctx.getString(R.string.onboarding_start)).performClick()
        rule.waitForIdle()
        val request = shadowOf(activity).lastRequestedPermission
        assertEquals(listOf(Manifest.permission.POST_NOTIFICATIONS), request.requestedPermissions.toList())
        // Still the onboarding while the dialog is open.
        assertTrue(shows(ctx.getString(R.string.onboarding_title)))
        // Deliver the denial the way the system does: through the Activity Result API's registry.
        val denial =
            Intent()
                .putExtra(RequestMultiplePermissions.EXTRA_PERMISSIONS, request.requestedPermissions)
                .putExtra(RequestMultiplePermissions.EXTRA_PERMISSION_GRANT_RESULTS, intArrayOf(PackageManager.PERMISSION_DENIED))
        activity.activityResultRegistry.dispatchResult(request.requestCode, Activity.RESULT_OK, denial)
        rule.waitUntil(TIMEOUT_MS) { shows(ctx.getString(R.string.history_empty)) }
        assertTrue(runBlocking { settings.settings.first() }.onboardingDone)
    }

    private companion object {
        const val TIMEOUT_MS = 5_000L
    }
}
