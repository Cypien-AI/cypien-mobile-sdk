import Foundation
import UIKit

/// Tracks form lifecycle events: form_start → form_input_fill → form_submit.
/// Direct mirror of `formTracker.ts` logic adapted for UIKit text fields.
///
/// Integration options:
///   A) Auto-tracking: registers as UITextFieldDelegate/UITextViewDelegate via notification observers
///      Works when `accessibilityIdentifier` on the form container matches a rule in `workspaceSetting.conversionSettings.forms`
///   B) Manual: call `FormTracker.shared.notifyFocus/notifyChange/notifySubmit` from your view controller
///
/// Key behaviors (mirrored from formTracker.ts):
///   - form_start: fired once per form per session (dedupe via startedForms set)
///   - form_input_fill: fired once per field per session (dedupe via filledFields map)
///   - KVKK compliance: field values never recorded — only field count / name (if trackFieldDetails=true)
internal final class FormTracker {

    static let shared = FormTracker()
    private init() {}

    // MARK: - Dedup sets
    // Mirror of `startedForms: Set<string>` and `filledFieldsPerForm: Map<string, Set<string>>` in formTracker.ts

    private var startedForms = Set<String>()
    private var filledFieldsPerForm = [String: Set<String>]()
    private let lock = NSLock()

    private var isTracking = false

    // MARK: - Start

    func start() {
        guard !isTracking else { return }
        isTracking = true
        registerNotifications()
        log("FormTracker started")
    }

    func stop() {
        isTracking = false
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - UITextField / UITextView system notifications

    private func registerNotifications() {
        // UITextField
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textFieldDidBeginEditing(_:)),
            name: UITextField.textDidBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textFieldDidEndEditing(_:)),
            name: UITextField.textDidEndEditingNotification,
            object: nil
        )

        // UITextView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textViewDidBeginEditing(_:)),
            name: UITextView.textDidBeginEditingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textViewDidEndEditing(_:)),
            name: UITextView.textDidEndEditingNotification,
            object: nil
        )
    }

    // MARK: - UITextField handlers

    @objc private func textFieldDidBeginEditing(_ notification: Notification) {
        guard let field = notification.object as? UITextField else { return }
        handleFocus(field: field)
    }

    @objc private func textFieldDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? UITextField else { return }
        // Only track if field has content — mirror of `if (target.value && target.value.trim() !== "")`
        guard let text = field.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        handleChange(field: field)
    }

    // MARK: - UITextView handlers

    @objc private func textViewDidBeginEditing(_ notification: Notification) {
        guard let view = notification.object as? UITextView else { return }
        handleFocusView(textView: view)
    }

    @objc private func textViewDidEndEditing(_ notification: Notification) {
        guard let view = notification.object as? UITextView else { return }
        guard let text = view.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        handleChangeView(textView: view)
    }

    // MARK: - Focus → form_start
    // Mirror of `handleFormStart(formId, formConfig)` in formTracker.ts

    private func handleFocus(field: UITextField) {
        guard let formId = findFormId(for: field) else { return }
        fireFormStart(formId: formId, fieldId: field.accessibilityIdentifier ?? field.placeholder ?? "field")
    }

    private func handleFocusView(textView: UITextView) {
        guard let formId = findFormIdForView(for: textView) else { return }
        fireFormStart(formId: formId, fieldId: textView.accessibilityIdentifier ?? "textview")
    }

    private func fireFormStart(formId: String, fieldId: String) {
        lock.lock()
        let alreadyStarted = startedForms.contains(formId)
        if !alreadyStarted {
            startedForms.insert(formId)
            filledFieldsPerForm[formId] = Set<String>()
        }
        lock.unlock()

        guard !alreadyStarted else { return }

        let rule = findRule(for: formId)
        let formName = rule?.name
        log("form_start: formId=\(formId)")
        CypienSDK.shared.conversionManager?.trackFormStart(formId: formId, formName: formName)
    }

    // MARK: - Change → form_input_fill
    // Mirror of `handleFormInputFill(...)` in formTracker.ts

    private func handleChange(field: UITextField) {
        guard let formId = findFormId(for: field) else { return }
        let fieldId = field.accessibilityIdentifier ?? field.placeholder ?? "unknown_field"
        fireFormInputFill(formId: formId, fieldId: fieldId, fieldType: "text")
    }

    private func handleChangeView(textView: UITextView) {
        guard let formId = findFormIdForView(for: textView) else { return }
        let fieldId = textView.accessibilityIdentifier ?? "textview"
        fireFormInputFill(formId: formId, fieldId: fieldId, fieldType: "textarea")
    }

    private func fireFormInputFill(formId: String, fieldId: String, fieldType: String) {
        lock.lock()
        var fields = filledFieldsPerForm[formId] ?? Set<String>()
        let alreadyFilled = fields.contains(fieldId)
        if !alreadyFilled {
            fields.insert(fieldId)
            filledFieldsPerForm[formId] = fields
        }
        let filledCount = fields.count
        lock.unlock()

        guard !alreadyFilled else {
            log("form_input_fill dedupe: formId=\(formId) fieldId=\(fieldId)")
            return
        }

        let rule = findRule(for: formId)
        let trackFieldDetails = rule?.trackFieldDetails ?? false

        var params: [String: Any] = [
            "form_id": formId,
            "fields_filled": filledCount
        ]
        if trackFieldDetails {
            // KVKK: only include if explicitly enabled
            params["field_name"] = fieldId
            params["field_type"] = fieldType
        }

        log("form_input_fill: formId=\(formId) field=\(trackFieldDetails ? fieldId : "[redacted]") total=\(filledCount)")
        CypienSDK.shared.conversionManager?.track(event: "form_input_fill", parameters: params)
    }

    // MARK: - Manual submit notification
    // Mirror of `handleFormSubmit(formId, formConfig)` in formTracker.ts

    func notifySubmit(formId: String) {
        guard isTracking else { return }

        lock.lock()
        let filledCount = filledFieldsPerForm[formId]?.count ?? 0
        lock.unlock()

        log("form_submit: formId=\(formId) fieldsFilledCount=\(filledCount)")

        let rule = findRule(for: formId)
        CypienSDK.shared.conversionManager?.trackFormSubmit(
            formId: formId,
            formName: rule?.name,
            fields: nil  // values never recorded
        )
    }

    // MARK: - Rule resolution helpers
    // Mirror of `conversionSettings.forms.find(r => r.formId === formId)` in formTracker.ts

    private func findRule(for formId: String) -> CypienFormConversionRule? {
        CypienSDK.shared.config?.workspaceSettings?.conversionSettings.forms
            .first { $0.formId == formId }
    }

    /// Walk up the view hierarchy to find the first container whose
    /// accessibilityIdentifier matches a form rule.
    private func findFormId(for view: UIView) -> String? {
        let rules = CypienSDK.shared.config?.workspaceSettings?.conversionSettings.forms ?? []
        return walkHierarchy(view: view, rules: rules)
    }

    private func findFormIdForView(for view: UIView) -> String? {
        findFormId(for: view)
    }

    private func walkHierarchy(view: UIView?, rules: [CypienFormConversionRule]) -> String? {
        var current = view?.superview
        while let v = current {
            if let aid = v.accessibilityIdentifier,
               rules.contains(where: { $0.formId == aid }) {
                return aid
            }
            current = v.superview
        }
        return nil
    }

    // MARK: - Session reset

    func resetForNewSession() {
        lock.lock(); defer { lock.unlock() }
        startedForms.removeAll()
        filledFieldsPerForm.removeAll()
    }

    private func log(_ msg: String) {
        CypienSDK.shared.log("[FormTracker] \(msg)")
    }
}

// MARK: - Public API on CypienSDK

extension CypienSDK {

    /// Manually notify SDK that a form was submitted.
    /// Call this from your form submit action when auto-detection is insufficient.
    ///
    /// - Parameter formId: The `accessibilityIdentifier` of the form container,
    ///   must match a rule in `workspaceSettings.conversionSettings.forms`.
    public func notifyFormSubmit(formId: String) {
        guard isInitialized else { return }
        FormTracker.shared.notifySubmit(formId: formId)
    }
}
