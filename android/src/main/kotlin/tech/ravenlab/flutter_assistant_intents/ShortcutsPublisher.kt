package tech.ravenlab.flutter_assistant_intents

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * Publishes the plugin's dynamic app shortcuts ("Add task", "Today").
 * Labels come from the Dart side so host apps can localize them.
 *
 * Shortcuts are published with [ShortcutManagerCompat.pushDynamicShortcut]
 * (additive, not rate-limited, reports usage) so the host app's own dynamic
 * shortcuts are never replaced or removed. Plugin shortcuts missing from the
 * latest config are removed by id; ownership is recognized by the
 * [FlutterAssistantIntentsPlugin.EXTRA_ACTION] extra, which host shortcuts
 * never carry.
 */
internal object ShortcutsPublisher {

    const val SHORTCUT_ID_ADD_TASK = "flutter_assistant_intents.add_task"
    const val SHORTCUT_ID_QUERY_TODAY = "flutter_assistant_intents.query_today"

    private const val RESOURCE_TYPE_DRAWABLE = "drawable"
    private const val RESOURCE_TYPE_MIPMAP = "mipmap"

    private const val DEFAULT_ADD_LABEL = "Add task"
    private const val DEFAULT_ADD_LONG_LABEL = "Add a new task"
    private const val DEFAULT_TODAY_LABEL = "Today"
    private const val DEFAULT_TODAY_LONG_LABEL = "Show today's tasks"

    private const val RANK_ADD_TASK = 0
    private const val RANK_QUERY_TODAY = 1
    private const val RANK_CUSTOM_BASE = 2

    fun publish(context: Context, config: Map<*, *>?) {
        val publishedIds = mutableSetOf<String>()
        if (config?.get("publishTaskShortcuts") as? Boolean != false) {
            publishedIds += publishTaskShortcuts(context, config)
        }
        publishedIds += publishCustomShortcuts(context, config?.get("customShortcuts") as? List<*>)
        removeStaleShortcuts(context, publishedIds)
    }

    /**
     * Reports that the user performed the shortcut's action inside the app,
     * which feeds launcher ranking and shortcut predictions. Unknown ids are
     * ignored by the system.
     */
    fun reportUsed(context: Context, id: String) {
        ShortcutManagerCompat.reportShortcutUsed(context, id)
    }

    /**
     * Reports every plugin shortcut (dynamic or pinned) bound to the custom
     * [action] as used. Returns whether at least one shortcut matched.
     */
    fun reportActionUsed(context: Context, action: String): Boolean {
        val extra = FlutterAssistantIntentsPlugin.CUSTOM_ACTION_PREFIX + action
        val ids = ShortcutManagerCompat.getShortcuts(
            context,
            ShortcutManagerCompat.FLAG_MATCH_DYNAMIC or ShortcutManagerCompat.FLAG_MATCH_PINNED,
        )
            .filter { shortcut ->
                shortcut.intents.any {
                    it.getStringExtra(FlutterAssistantIntentsPlugin.EXTRA_ACTION) == extra
                }
            }
            .map { it.id }
            .distinct()
        ids.forEach { ShortcutManagerCompat.reportShortcutUsed(context, it) }
        return ids.isNotEmpty()
    }

    /** Whether the default launcher accepts pin requests. */
    fun isPinSupported(context: Context): Boolean =
        ShortcutManagerCompat.isRequestPinShortcutSupported(context)

    /**
     * Asks the launcher to pin the custom shortcut described by [entry]
     * (the Dart `AndroidCustomShortcut.toMap()` format). Returns false when
     * pinning is unsupported or the entry lacks an id or action.
     */
    fun requestPin(context: Context, entry: Map<*, *>?): Boolean {
        if (!isPinSupported(context)) return false
        val shortcut = buildCustomShortcut(context, entry, RANK_CUSTOM_BASE) ?: return false
        return ShortcutManagerCompat.requestPinShortcut(context, shortcut, null)
    }

    private fun publishTaskShortcuts(context: Context, labels: Map<*, *>?): List<String> {
        val addShortcut = buildShortcut(
            context = context,
            id = SHORTCUT_ID_ADD_TASK,
            action = FlutterAssistantIntentsPlugin.ACTION_ADD_TASK,
            label = labels.string("addTaskLabel") ?: DEFAULT_ADD_LABEL,
            longLabel = labels.string("addTaskLongLabel") ?: DEFAULT_ADD_LONG_LABEL,
            iconRes = R.drawable.flutter_assistant_intents_add_task,
            rank = RANK_ADD_TASK,
        )
        val todayShortcut = buildShortcut(
            context = context,
            id = SHORTCUT_ID_QUERY_TODAY,
            action = FlutterAssistantIntentsPlugin.ACTION_QUERY_TODAY,
            label = labels.string("queryTodayLabel") ?: DEFAULT_TODAY_LABEL,
            longLabel = labels.string("queryTodayLongLabel") ?: DEFAULT_TODAY_LONG_LABEL,
            iconRes = R.drawable.flutter_assistant_intents_today,
            rank = RANK_QUERY_TODAY,
        )
        ShortcutManagerCompat.pushDynamicShortcut(context, addShortcut)
        ShortcutManagerCompat.pushDynamicShortcut(context, todayShortcut)
        return listOf(SHORTCUT_ID_ADD_TASK, SHORTCUT_ID_QUERY_TODAY)
    }

    private fun publishCustomShortcuts(context: Context, customShortcuts: List<*>?): List<String> {
        val publishedIds = mutableListOf<String>()
        customShortcuts.orEmpty().forEachIndexed { index, raw ->
            val shortcut = buildCustomShortcut(context, raw as? Map<*, *>, RANK_CUSTOM_BASE + index)
                ?: return@forEachIndexed
            ShortcutManagerCompat.pushDynamicShortcut(context, shortcut)
            publishedIds += shortcut.id
        }
        return publishedIds
    }

    /** Builds a custom shortcut from its Dart map; null without an id or action. */
    private fun buildCustomShortcut(context: Context, entry: Map<*, *>?, rank: Int): ShortcutInfoCompat? {
        val id = entry.string("id") ?: return null
        val action = entry.string("action") ?: return null
        return buildShortcut(
            context = context,
            id = id,
            action = FlutterAssistantIntentsPlugin.CUSTOM_ACTION_PREFIX + action,
            label = entry.string("shortLabel") ?: action,
            longLabel = entry.string("longLabel")
                ?: entry.string("shortLabel")
                ?: action,
            iconRes = resolveHostIcon(context, entry.string("icon"))
                ?: R.drawable.flutter_assistant_intents_action,
            rank = rank,
        )
    }

    /**
     * Removes plugin shortcuts that are no longer configured, e.g. a custom
     * shortcut dropped from the config or the task preset after
     * `publishTaskShortcuts` was turned off. Pinned copies stay pinned.
     */
    private fun removeStaleShortcuts(context: Context, publishedIds: Set<String>) {
        try {
            val staleIds = ShortcutManagerCompat.getDynamicShortcuts(context)
                .filter { it.id !in publishedIds && it.isPublishedByPlugin() }
                .map { it.id }
            if (staleIds.isNotEmpty()) {
                ShortcutManagerCompat.removeDynamicShortcuts(context, staleIds)
            }
        } catch (e: RuntimeException) {
            // Best-effort cleanup added in 1.5.0: the shortcuts above were
            // already published, and a failing cleanup must not turn a call
            // that succeeded before 1.5.0 into a shortcuts_failed error. The
            // next updateShortcuts() retries it.
        }
    }

    /** Looks up a host app drawable (then mipmap) by name; null if absent. */
    // Name-based lookup is the point here: the name comes from Dart, there is no R field.
    @SuppressLint("DiscouragedApi")
    private fun resolveHostIcon(context: Context, name: String?): Int? {
        if (name == null) return null
        return listOf(RESOURCE_TYPE_DRAWABLE, RESOURCE_TYPE_MIPMAP)
            .map { type -> context.resources.getIdentifier(name, type, context.packageName) }
            .firstOrNull { it != 0 }
    }

    private fun ShortcutInfoCompat.isPublishedByPlugin(): Boolean =
        intents.any { it.hasExtra(FlutterAssistantIntentsPlugin.EXTRA_ACTION) }

    private fun buildShortcut(
        context: Context,
        id: String,
        action: String,
        label: String,
        longLabel: String,
        iconRes: Int,
        rank: Int,
    ): ShortcutInfoCompat {
        val launchIntent = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?: throw IllegalStateException(
                "No launch intent for package ${context.packageName}; " +
                    "cannot publish app shortcuts",
            )
        launchIntent.putExtra(FlutterAssistantIntentsPlugin.EXTRA_ACTION, action)
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return ShortcutInfoCompat.Builder(context, id)
            .setShortLabel(label)
            .setLongLabel(longLabel)
            .setIcon(IconCompat.createWithResource(context, iconRes))
            .setRank(rank)
            .setIntent(launchIntent)
            .build()
    }

    private fun Map<*, *>?.string(key: String): String? =
        (this?.get(key) as? String)?.takeIf { it.isNotBlank() }
}
