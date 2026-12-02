package tech.ravenlab.flutter_assistant_intents

import android.app.Activity
import android.content.Context
import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Android entry point.
 *
 * App Actions built-in intents (the closest Android analogue of iOS App
 * Intents) are a legacy path Google stopped investing in after winding down
 * Assistant features; their successor, AppFunctions, is still alpha and not
 * broadly available (see [AppFunctionsIntegration]). The honest MVP is
 * dynamic app shortcuts: launcher long-press shortcuts that launch the app
 * with an action extra, which this plugin routes into the same Dart handlers
 * used by iOS. Hosts that add `androidx.core:core-google-shortcuts` get the
 * pushed shortcuts donated to Google surfaces automatically.
 */
class FlutterAssistantIntentsPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    ActivityAware,
    PluginRegistry.NewIntentListener {

    companion object {
        private const val CHANNEL_NAME = "tech.ravenlab/flutter_assistant_intents"

        const val EXTRA_ACTION = "tech.ravenlab.flutter_assistant_intents.action"
        const val ACTION_ADD_TASK = "add_task"
        const val ACTION_QUERY_TODAY = "query_today"

        /** Prefix marking an app-defined action id (generic action layer). */
        const val CUSTOM_ACTION_PREFIX = "custom:"

        private const val METHOD_HANDLERS_REGISTERED = "handlers.registered"
        private const val METHOD_UPDATE_SHORTCUTS = "shortcuts.update"
        private const val METHOD_REPORT_SHORTCUT_USED = "shortcuts.reportUsed"
        private const val METHOD_DONATE_ADD_TASK = "donations.addTask"
        private const val METHOD_DONATE_COMPLETE_TASK = "donations.completeTask"
        private const val METHOD_DONATE_QUERY_TASKS = "donations.queryTasks"
        private const val METHOD_DONATE_ACTION = "donations.action"
        private const val METHOD_IS_PIN_SUPPORTED = "shortcuts.isPinSupported"
        private const val METHOD_REQUEST_PIN = "shortcuts.requestPin"
        private const val FILTER_TODAY = "today"
        private const val METHOD_INTENT_ADD_TASK = "intent.addTask"
        private const val METHOD_INTENT_QUERY_TASKS = "intent.queryTasks"
        private const val METHOD_INTENT_PERFORM_ACTION = "intent.performAction"
    }

    private var channel: MethodChannel? = null
    private var applicationContext: Context? = null
    private var activityBinding: ActivityPluginBinding? = null

    private var handlersRegistered = false
    private var pendingAction: String? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        applicationContext = null
        handlersRegistered = false
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            METHOD_HANDLERS_REGISTERED -> {
                handlersRegistered = true
                dispatchPendingAction()
                result.success(null)
            }

            METHOD_UPDATE_SHORTCUTS -> {
                val context = applicationContext
                if (context == null) {
                    result.error("no_context", "Plugin is not attached to a context", null)
                    return
                }
                try {
                    ShortcutsPublisher.publish(context, call.arguments as? Map<*, *>)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("shortcuts_failed", e.message, null)
                }
            }

            METHOD_REPORT_SHORTCUT_USED ->
                reportShortcutUsed(call.argument<String>("id"), result)

            METHOD_DONATE_ADD_TASK ->
                reportShortcutUsed(ShortcutsPublisher.SHORTCUT_ID_ADD_TASK, result)

            METHOD_DONATE_QUERY_TASKS -> {
                val shortcutId = ShortcutsPublisher.SHORTCUT_ID_QUERY_TODAY
                    .takeIf { call.argument<String>("filter") == FILTER_TODAY }
                reportShortcutUsed(shortcutId, result)
            }

            // No launcher shortcut completes a task, so there is nothing to report.
            METHOD_DONATE_COMPLETE_TASK -> result.success(null)

            METHOD_DONATE_ACTION -> withContext(result, "report_failed") { context ->
                val action = call.argument<String>("action")
                action != null && ShortcutsPublisher.reportActionUsed(context, action)
            }

            METHOD_IS_PIN_SUPPORTED -> withContext(result, "pin_failed") { context ->
                ShortcutsPublisher.isPinSupported(context)
            }

            METHOD_REQUEST_PIN -> withContext(result, "pin_failed") { context ->
                ShortcutsPublisher.requestPin(context, call.arguments as? Map<*, *>)
            }

            else -> result.notImplemented()
        }
    }

    /** Answers [result] with [body]'s value, or an error with [errorCode]. */
    private fun withContext(
        result: MethodChannel.Result,
        errorCode: String,
        body: (Context) -> Any?,
    ) {
        val context = applicationContext
        if (context == null) {
            result.error("no_context", "Plugin is not attached to a context", null)
            return
        }
        try {
            result.success(body(context))
        } catch (e: Exception) {
            result.error(errorCode, e.message, null)
        }
    }

    /** Reports [shortcutId] as used; a null id answers success without a report. */
    private fun reportShortcutUsed(shortcutId: String?, result: MethodChannel.Result) {
        val context = applicationContext
        if (context == null) {
            result.error("no_context", "Plugin is not attached to a context", null)
            return
        }
        try {
            shortcutId?.let { ShortcutsPublisher.reportUsed(context, it) }
            result.success(null)
        } catch (e: Exception) {
            result.error("report_failed", e.message, null)
        }
    }

    // region ActivityAware — capture the launch intent from shortcuts

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addOnNewIntentListener(this)
        captureAction(binding.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() = detachActivity()

    override fun onNewIntent(intent: Intent): Boolean {
        val consumed = captureAction(intent)
        if (consumed) {
            activityBinding?.activity?.let { keepIntentFresh(it, intent) }
        }
        return consumed
    }

    private fun detachActivity() {
        activityBinding?.removeOnNewIntentListener(this)
        activityBinding = null
    }

    /** Stores the shortcut action from [intent]; dispatches when Dart is ready. */
    private fun captureAction(intent: Intent?): Boolean {
        val action = intent?.getStringExtra(EXTRA_ACTION) ?: return false
        // Clear the extra so a config change does not replay the action.
        intent.removeExtra(EXTRA_ACTION)
        pendingAction = action
        if (handlersRegistered) {
            dispatchPendingAction()
        }
        return true
    }

    private fun keepIntentFresh(activity: Activity, intent: Intent) {
        activity.intent = intent
    }

    private fun dispatchPendingAction() {
        val action = pendingAction ?: return
        val channel = channel ?: return
        pendingAction = null
        when {
            // Shortcuts cannot carry free-form text, so the title is empty —
            // the Dart contract documents this as "open the add-task flow".
            action == ACTION_ADD_TASK -> channel.invokeMethod(
                METHOD_INTENT_ADD_TASK,
                mapOf("title" to ""),
            )

            action == ACTION_QUERY_TODAY -> channel.invokeMethod(
                METHOD_INTENT_QUERY_TASKS,
                mapOf("filter" to "today"),
            )

            action.startsWith(CUSTOM_ACTION_PREFIX) -> channel.invokeMethod(
                METHOD_INTENT_PERFORM_ACTION,
                mapOf(
                    "action" to action.removePrefix(CUSTOM_ACTION_PREFIX),
                    "parameters" to emptyMap<String, Any?>(),
                ),
            )
        }
    }

    // endregion
}
