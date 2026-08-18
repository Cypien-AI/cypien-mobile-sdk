package io.cypien.sdk

import android.net.Uri
import io.cypien.sdk.content.ContentManager
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.content.TriggerManager
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienDynamicContentRule
import io.cypien.sdk.core.CypienInterestHierarchy
import io.cypien.sdk.core.CypienInterestNode
import io.cypien.sdk.core.CypienScreenType
import io.cypien.sdk.core.CypienTriggerConfig
import io.cypien.sdk.core.CypienTriggerContent
import io.cypien.sdk.core.CypienWorkspaceConversionSettings
import io.cypien.sdk.core.CypienWorkspacePageSettings
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.RuntimeCoordinator
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SearchManager
import io.cypien.sdk.storage.StorageProvider
import java.net.URL
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.LooperMode

@ExperimentalCoroutinesApi
@RunWith(RobolectricTestRunner::class)
@LooperMode(LooperMode.Mode.LEGACY)
class RuntimeCoordinatorTest {
    private val dispatcher = StandardTestDispatcher()
    private val scope = TestScope(dispatcher)
    private val deepLinkCalls = mutableListOf<Pair<Uri, Boolean>>()
    private lateinit var storage: StorageProvider
    private lateinit var screenManager: ScreenManager
    private lateinit var interestManager: InterestManager
    private lateinit var dynamicContentManager: DynamicContentManager
    private lateinit var triggerManager: TriggerManager
    private lateinit var runtime: RuntimeCoordinator

    @Before
    fun setUp() {
        Dispatchers.setMain(dispatcher)
        val config = CypienConfig(
            workspaceId = "runtime-tests",
            endpointURL = URL("https://example.test/v1/track")
        )
        storage = StorageProvider(RuntimeEnvironment.getApplication())
        screenManager = ScreenManager(config)
        interestManager = InterestManager(storage, config)
        dynamicContentManager = DynamicContentManager()
        triggerManager = TriggerManager()
        runtime = RuntimeCoordinator(
            scope = scope,
            screenManager = screenManager,
            interestManager = interestManager,
            searchManager = SearchManager,
            contentManager = ContentManager(config),
            dynamicContentManager = dynamicContentManager,
            triggerManager = triggerManager,
            installSettings = { CypienSDK.workspaceSettings = it },
            handleDeepLink = { uri, trackScreen -> deepLinkCalls += uri to trackScreen }
        )
        runtime.settingsDidInstall(CypienWorkspaceSettings.empty, null)
    }

    @After
    fun tearDown() {
        triggerManager.reset()
        dynamicContentManager.reset()
        interestManager.reset()
        SearchManager.reset()
        runtime.settingsDidInstall(CypienWorkspaceSettings.empty, null)
        Dispatchers.resetMain()
    }

    @Test
    fun screenReactionOrderAndSessionReset() {
        val reactions = mutableListOf<String>()
        triggerManager.onTrigger { reactions += "trigger" }
        dynamicContentManager.onAction { reactions += "dynamic" }
        runtime.settingsDidInstall(experienceSettings(), null)

        screenManager.trackScreen("first", null, null)
        screenManager.trackScreen("home", null, null)
        SearchManager.track("boots", "SEARCH")
        runtime.screenDidChange("home", CypienScreenType.HOME)

        assertEquals(listOf("trigger", "dynamic"), reactions)
        assertEquals("first", screenManager.currentScreen?.previousScreen)
        assertEquals(1, SearchManager.getSearchTracks().size)

        runtime.sessionDidStart()

        assertNull(screenManager.currentScreen?.previousScreen)
        assertTrue(SearchManager.getSearchTracks().isEmpty())
        runtime.screenDidChange("home", CypienScreenType.HOME)
        assertEquals(listOf("trigger", "dynamic", "trigger", "dynamic"), reactions)
    }

    @Test
    fun settingsInstallRefreshesDerivedStateReplaysLinkAndReevaluatesScreen() {
        runtime.settingsDidInstall(
            workspace(CypienInterestHierarchy(listOf(CypienInterestNode("parent", name = "Parent")))),
            null
        )
        interestManager.setOverride("parent", 30)
        assertTrue(interestManager.subInterests.isEmpty())
        screenManager.trackScreen("home", null, null)

        val reactions = mutableListOf<String>()
        triggerManager.onTrigger { reactions += "trigger" }
        dynamicContentManager.onAction { reactions += "dynamic" }
        val pending = Uri.parse("myapp://home?utm_source=test")

        runtime.settingsDidInstall(
            experienceSettings(
                CypienInterestHierarchy(
                    listOf(
                        CypienInterestNode("parent", name = "Parent"),
                        CypienInterestNode("child", name = "Child", parentId = "parent")
                    )
                )
            ),
            pending
        )

        assertEquals(listOf("child"), interestManager.subInterests)
        assertEquals(1, deepLinkCalls.size)
        assertEquals(pending, deepLinkCalls.first().first)
        assertFalse(deepLinkCalls.first().second)
        assertEquals(listOf("trigger", "dynamic"), reactions)
    }

    private fun experienceSettings(hierarchy: CypienInterestHierarchy? = null) = workspace(
        hierarchy = hierarchy,
        dynamicContents = listOf(
            CypienDynamicContentRule(UUID.randomUUID().toString(), "show", "hero")
        ),
        triggers = listOf(
            CypienTriggerConfig(
                uid = UUID.randomUUID().toString(),
                type = "banner",
                content = CypienTriggerContent(title = "Hello"),
                maxShowCount = 0,
                cooldownHours = 0
            )
        )
    )

    private fun workspace(
        hierarchy: CypienInterestHierarchy? = null,
        dynamicContents: List<CypienDynamicContentRule> = emptyList(),
        triggers: List<CypienTriggerConfig> = emptyList()
    ) = CypienWorkspaceSettings(
        pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
        conversionSettings = CypienWorkspaceConversionSettings(),
        interestHierarchy = hierarchy,
        dynamicContents = dynamicContents,
        triggers = triggers
    )
}
