package io.cypien.sdk.trackers

import android.app.Application
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import io.cypien.sdk.core.CypienSDK
import java.util.concurrent.ConcurrentHashMap

/**
 * Tracks form lifecycle events: form_start → form_input_fill → form_submit.
 * Android mirror of iOS `FormTracker.swift`.
 *
 * Platform difference:
 *   iOS: UITextField notifications (global, automatic)
 *   Android: ActivityLifecycleCallbacks — on each Activity resume, walks
 *   view hierarchy to attach TextWatcher/FocusChangeListener to EditTexts
 *   whose parent container tag matches a form rule.
 *
 * Tag-based matching: set `view.tag = "your_form_id"` on the container ViewGroup
 * to match against `CypienFormConversionRule.formId`.
 */
object FormTracker {

    private val startedForms    = ConcurrentHashMap.newKeySet<String>()
    private val filledFields    = ConcurrentHashMap<String, MutableSet<String>>()

    @Volatile private var isTracking = false

    fun start(application: Application) {
        isTracking = true
    }

    fun stop() { isTracking = false }

    // MARK: - Attach to root view (call from Activity.onResume or Fragment.onResume)

    fun attachToView(rootView: View) {
        if (!isTracking) return
        walkAndAttach(rootView)
    }

    private fun walkAndAttach(view: View) {
        if (view is ViewGroup) {
            // Check if this container is a registered form
            val formId = view.tag?.toString()
            if (formId != null && isRegisteredFormId(formId)) {
                attachFormListeners(view, formId)
            }
            for (i in 0 until view.childCount) walkAndAttach(view.getChildAt(i))
        }
    }

    // MARK: - Attach listeners to form container

    private fun attachFormListeners(container: ViewGroup, formId: String) {
        for (i in 0 until container.childCount) {
            val child = container.getChildAt(i)
            if (child is EditText && child.getTag(R.id.cypien_form_attached) == null) {
                child.setTag(R.id.cypien_form_attached, true)
                attachEditTextListeners(child, formId)
            } else if (child is ViewGroup) {
                attachFormListeners(child, formId)
            }
        }
    }

    private fun attachEditTextListeners(field: EditText, formId: String) {
        val fieldId = field.tag?.toString()
            ?: field.hint?.toString()
            ?: field.id.toString()

        // form_start — on first focus
        field.setOnFocusChangeListener { _, hasFocus ->
            if (hasFocus) fireFormStart(formId)
        }

        // form_input_fill — on focus lost with content
        field.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) {
                if (!s.isNullOrBlank()) fireFormInputFill(formId, fieldId)
            }
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, a: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
    }

    // MARK: - Event firing

    private fun fireFormStart(formId: String) {
        if (!startedForms.add(formId)) return   // already started
        filledFields[formId] = mutableSetOf()

        val rule = findRule(formId)
        CypienSDK.conversionManager?.trackFormStart(formId, rule?.name)
        CypienSDK.log("[FormTracker] form_start: $formId")
    }

    private fun fireFormInputFill(formId: String, fieldId: String) {
        val fields = filledFields.getOrPut(formId) { mutableSetOf() }
        if (!fields.add(fieldId)) return    // already tracked

        val rule  = findRule(formId)
        val count = fields.size
        val params = mutableMapOf<String, Any>("form_id" to formId, "fields_filled" to count)
        if (rule?.trackFieldDetails == true) params["field_name"] = fieldId

        CypienSDK.conversionManager?.track("form_input_fill", params)
        CypienSDK.log("[FormTracker] form_input_fill: $formId field=$fieldId total=$count")
    }

    fun notifySubmit(formId: String) {
        val count = filledFields[formId]?.size ?: 0
        val rule  = findRule(formId)
        CypienSDK.conversionManager?.trackFormSubmit(formId, rule?.name, null)
        CypienSDK.log("[FormTracker] form_submit: $formId fieldsFilledCount=$count")
    }

    fun resetForNewSession() {
        startedForms.clear()
        filledFields.clear()
    }

    private fun isRegisteredFormId(formId: String): Boolean =
        CypienSDK.config?.workspaceSettings?.conversionSettings?.forms
            ?.any { it.formId == formId } == true

    private fun findRule(formId: String) =
        CypienSDK.config?.workspaceSettings?.conversionSettings?.forms
            ?.firstOrNull { it.formId == formId }
}

// resource ID stub (in a real build this comes from R.id)
private object R { object id { const val cypien_form_attached = 0x7f0b0001 } }
