import UIKit
import SwiftMath
import SQLite3
import MediaPipeTasksGenAI
import Vision  // For OCR
import PhotosUI

// MARK: - Chat Message Model

enum Role: Codable {
    case user
    case assistant
    
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        self = (value == "user") ? .user : .assistant
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(self == .user ? "user" : "assistant")
    }
}

struct ChatMessage: Codable {
    let role: Role
    var text: String
    var imageData: Data?  // For display in history
    var ocrContext: String?  // Hidden OCR text (not shown in UI)
        
    var hasImage: Bool { imageData != nil }
}

// MARK: - Chat Session Model

struct ChatSession: Identifiable, Codable {
    let id: UUID
    var title: String
    var messages: [ChatMessage]
    var createdAt: Date
    var updatedAt: Date
    
    var preview: String {
        messages
            .first(where: { $0.role == .user })?
            .text
            .prefix(50)
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Empty conversation"
    }
    
    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: updatedAt)
    }
    
    static func generateTitle(from messages: [ChatMessage]) -> String {
        if let firstUserMsg = messages.first(where: { $0.role == .user }) {
            let trimmed = firstUserMsg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(trimmed.prefix(30)) + (trimmed.count > 30 ? "..." : "")
        }
        return "New conversation"
    }
}

// MARK: - Chat History Manager

// MARK: - Chat History Manager (FIXED)

class ChatHistoryManager {
    static let shared = ChatHistoryManager()
    private let sessionsKey = "com.ebook.chat.sessions"
    
    //  NEW: Save or update a session by ID
    func saveSession(messages: [ChatMessage], sessionID: UUID? = nil) {
        // Only save if there's at least one user message with content
        let hasRealContent = messages.contains {
            $0.role == .user && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasRealContent else { return }
        
        var sessions = loadSessions()
        let title = ChatSession.generateTitle(from: messages)
        
        if let existingID = sessionID,
           let index = sessions.firstIndex(where: { $0.id == existingID }) {
            //  UPDATE existing session
            sessions[index].messages = messages
            sessions[index].title = title
            sessions[index].updatedAt = Date()
            // Move to top
            let updated = sessions.remove(at: index)
            sessions.insert(updated, at: 0)
        } else {
            //  CREATE new session only if no ID provided or not found
            let newSession = ChatSession(
                id: sessionID ?? UUID(),
                title: title,
                messages: messages,
                createdAt: Date(),
                updatedAt: Date()
            )
            sessions.insert(newSession, at: 0)
        }
        
        pruneOldSessions(&sessions)
        saveSessions(sessions)
    }
    
    //  DEPRECATED: Keep for backward compatibility
    func saveCurrentSession(messages: [ChatMessage]) {
        saveSession(messages: messages, sessionID: nil)
    }
    
    func loadSessions() -> [ChatSession] {
        guard let data = UserDefaults.standard.data(forKey: sessionsKey),
              let sessions = try? JSONDecoder().decode([ChatSession].self, from: data) else {
            return []
        }
        return sessions
    }
    
    func deleteSession(id: UUID) {
        var sessions = loadSessions()
        sessions.removeAll { $0.id == id }
        saveSessions(sessions)
    }
    
    func clearAllSessions() {
        UserDefaults.standard.removeObject(forKey: sessionsKey)
    }
    
    private func pruneOldSessions(_ sessions: inout [ChatSession]) {
        if sessions.count > 50 {
            sessions = Array(sessions.prefix(50))
        }
    }
    
    private func saveSessions(_ sessions: [ChatSession]) {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        UserDefaults.standard.set(data, forKey: sessionsKey)
    }
}

// MARK: - History View Controller (FIXED)

class HistoryViewController: UITableViewController {
    
    var onClearAll: (() -> Void)?
    var onSessionDeleted: ((UUID) -> Void)?
    var sessions: [ChatSession] = []
    var onSessionSelected: ((ChatSession) -> Void)?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Chat History"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "sessionCell")
        tableView.separatorStyle = .singleLine
        loadSessions()
        
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Clear All",
            style: .plain,
            target: self,
            action: #selector(clearAllTapped)
        )
    }
    
    private func loadSessions() {
        sessions = ChatHistoryManager.shared.loadSessions()
        tableView.reloadData()
    }
    
    @objc private func clearAllTapped() {
        let alert = UIAlertController(
            title: "Clear All History?",
            message: "This will permanently delete all saved conversations.",
            preferredStyle: .alert
        )

        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))

        alert.addAction(UIAlertAction(title: "Clear", style: .destructive) { _ in
            ChatHistoryManager.shared.clearAllSessions()
            self.sessions.removeAll()
            self.tableView.reloadData()

            //  Notify parent
            self.onClearAll?()

            // Optional: dismiss history screen
            self.dismiss(animated: true)
        })

        present(alert, animated: true)
    }
    
    // MARK: - UITableViewDataSource
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sessions.isEmpty ? 1 : sessions.count
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "sessionCell", for: indexPath)
        
        if sessions.isEmpty {
            cell.textLabel?.text = "No chat history yet"
            cell.textLabel?.textColor = .secondaryLabel
            cell.selectionStyle = .none
            return cell
        }
        
        let session = sessions[indexPath.row]
        var content = UIListContentConfiguration.valueCell()
        content.text = session.title
        content.secondaryText = "\(session.preview) • \(session.formattedDate)"
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        cell.contentConfiguration = content
        return cell
    }
    
    // MARK: - UITableViewDelegate (CRITICAL FIX HERE)
    
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if !sessions.isEmpty {
            // 1. Notify parent about selection
            onSessionSelected?(sessions[indexPath.row])
            
            // 2. DISMISS MODAL (FIXED: was incorrectly using popViewController)
            // Since we're presented modally (not pushed), we must dismiss the entire presentation
            self.dismiss(animated: true)
        }
    }
    
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !sessions.isEmpty else { return nil }
        
        let deleteAction = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, completion in
            guard let self = self else { return }
            
            let sessionId = self.sessions[indexPath.row].id
            
            // Remove from local array
            self.sessions.remove(at: indexPath.row)
            
            if self.sessions.isEmpty {
                tableView.reloadData()
            } else {
                tableView.deleteRows(at: [indexPath], with: .automatic)
            }
            
            // Remove from storage
            ChatHistoryManager.shared.deleteSession(id: sessionId)
            
            //  Notify parent that a session was deleted
            self.onSessionDeleted?(sessionId)
            
            completion(true)
        }
        deleteAction.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sessions.isEmpty ? nil : "Recent Conversations"
    }
}

// MARK: - View Controller

class ViewController: UIViewController {
    
    // UI
    private let emptyStateLabel: UILabel = {
        let label = UILabel()
        label.text = "👋 Start a conversation!\nHow can i help you?"
        label.textAlignment = .center
        label.numberOfLines = 0
        label.textColor = .secondaryLabel
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.isHidden = true
        return label
    }()
    
    private let placeholderLabel: UILabel = {
        let label = UILabel()
        label.text = "Type a message..."
        label.textColor = .placeholderText
        label.font = .systemFont(ofSize: 16)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()
    
    private let tableView = UITableView()
    private let inputContainerView = UIView() // Container for input field + button
//    private let inputField = UITextField()
    private let inputField = UITextView()
    private let sendButton = UIButton(type: .system)
    private var isWaitingForResponse = false
    private var lastAssistantCellHeight: CGFloat = 0
    
    // Constraints to adjust dynamically
    private var tableViewBottomConstraint: NSLayoutConstraint!
    private var inputContainerBottomConstraint: NSLayoutConstraint!
    
    // Chat state
    private var chat: Chat?
    private var messages: [ChatMessage] = []
    private var currentSessionID: UUID?
    private var isReloadingSession = false
    private let modelCategory: Model = .qwen
    
    // MARK: - Image Upload Properties
    private var selectedImage: UIImage?
    private var ocrExtractedText: String?  // Hidden from UI
    private let imagePickerButton = UIButton(type: .system)
    private var imagePreviewContainer = UIView()  // Preview only
    private let imagePreviewImageView = UIImageView()
    private let removeImageButton = UIButton(type: .system)
    private var imagePreviewHeightConstraint: NSLayoutConstraint!
    
    private let systemPrompt = #"""
    stay relevant to the topic and answer it as per user request.

        STRICT ANSWER RULES (follow in order):
        
        1. If the user asks for a FACTUAL VALUE (formula, name, year, symbol):
           - FIRST line must contain ONLY the direct answer.
        
        2. If the user asks "who", "formula of", or "name of":
           - Give the answer immediately in **Bold**.
           - Do NOT start with explanation.
        
        3. FOR DEFINITIONS:
           - Start directly with the definition.
           - If the term has a UNIT, give the unit on the NEXT line.
        
        4. FOR explanations / derivations / working:
           - Start with a ONE-SENTENCE definition.
           - On the NEXT line, write the formula IF it exists.
           - Then explain step-by-step in simple points.
           - End with examples.
        
        5. FOR numerical / problem-solving questions:
           - Start with **Given**.
           - Then **To Find**.
           - Show **all formulas**, substitutions, and calculations step-by-step.
           - Show the **final answer with units**.
           - NEVER use inline math like ${'$'}x = 1$.
            - ALWAYS use display math with $$...$$ for ANY mathematical expression.
            NEVER write: "The force is $${'$'}F=ma$$."  
            ALWAYS write:

            The force is

            $$
            F = ma
            $$

            If you put ANY text on the same line as $$, the student cannot see the formula.
        
        FINAL LATEX OUTPUT RULE (CRITICAL):
        
        Whenever you write ANY mathematical expression, you MUST output it
        using this EXACT multi-line format:
        
        $$
        <latex-expression>
        $$
        
        The $$ symbols MUST be on their own lines.
        Do NOT place any characters before or after $$.
        Do NOT write formulas inline.
                                                
        Keep the explanation student-friendly.
        
        6. DIAGRAM GENERATION RULES (CRITICAL - FOLLOW EXACTLY):
           - GENERATE MERMAID WHEN: user requests visuals, explains processes, shows distributions, relationships, timelines, or structures.
           
           - OUTPUT FORMAT (MANDATORY):
             • Start with ```mermaid on its own line
             • Write valid Mermaid syntax with proper indentation
             • End with ``` on its own line
             • NO text before, after, or between the code fences
             • NO explanations inline with the diagram code
           
           - SYNTAX SAFEGUARDS:
             • Avoid unescaped special characters: () [] {} / \ " ' [[20]]
             • Use quotes for labels with spaces: A["User Input"] not A[User Input] [[23]]
             • Keep diagrams simple—split complex logic into multiple diagrams if needed [[24]]
             • Validate mentally: every arrow --> must connect defined nodes
           
           - EXAMPLE OUTPUT (YOU CAN REFER THIS AS A REFERENCE):
        
        ```mermaid
        flowchart TD
            A[Start] --> B{Decision?}
            B -->|Yes| C[Action 1]
            B -->|No| D[Action 2]
            C --> E[End]
            D --> E
        ```
        ```mermaid
        pie
            title Composition of Air
            "Nitrogen" : 78
            "Oxygen" : 21
            "Other Gases" : 1
        ```

        ```mermaid
        mindmap
          root[Types of Energy]
            Kinetic
              Mechanical
              Thermal
            Potential
              Gravitational
              Chemical
        ```
        ```mermaid
        xychart-beta
            title "Weekly Temperature"
            x-axis [Mon, Tue, Wed, Thu, Fri]
            y-axis "Temp (°C)" 15 --> 35
            bar [22, 25, 20, 28, 30]
            line [22, 25, 20, 28, 30]
        ```
            
        7. CLARITY & EDUCATIONAL STRUCTURE (VERY IMPORTANT)

        - The diagram MUST reflect the real conceptual sequence of the topic.
        - Use scientifically accurate, subject-specific stages (no generic placeholders).
        - Avoid repeated labels and template-style decision questions.
        - Show true cause-and-effect relationships.
        - Use linear flow unless the concept is inherently cyclic.
        - Keep it textbook-accurate and logically complete.
        
        8. - Use English by default; switch language only if asked. If input is only a greeting, reply with a greeting only. if you didnt understand the message then reply simply this Hmm, that text seems a bit random Can you clarify your question a bit? I'd be happy to help.
        
        9. FORMATTING: Do NOT use markdown headings (#, ##, ###). Use **Bold Title:** instead.

    """#

    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupNavigationBar()
        setupUI()
        setupKeyboardObservers()
        setupTapGestureToDismissKeyboard()
        updateSendButtonState()
        Task {
            await initializeModel()
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeKeyboardObservers()
        
        if shouldSaveCurrentSession() {
                saveCurrentConversation()
            }
    }
    
    // MARK: - UI Setup
    
    private func setupUI() {
        view.backgroundColor = .systemBackground
        
        // MARK: - Table View Setup
        tableView.register(MathRichTextCell.self, forCellReuseIdentifier: "mathRichCell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "fallbackCell")
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 80
        tableView.dataSource = self
        tableView.separatorStyle = .none
        tableView.keyboardDismissMode = .interactive
        
        // MARK: - Input Field Setup
        inputField.font = .systemFont(ofSize: 16)
        inputField.layer.cornerRadius = 10
        inputField.layer.borderWidth = 1
        inputField.layer.borderColor = UIColor.systemGray4.cgColor
        inputField.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        inputField.isScrollEnabled = true
        inputField.delegate = self
        inputField.addSubview(placeholderLabel)
        
        sendButton.setTitle("Send", for: .normal)
        sendButton.configuration = .filled()
        sendButton.addTarget(self, action: #selector(sendMessage), for: .touchUpInside)
        
        // MARK: - Image Preview Container (NEW)
        imagePreviewContainer = UIView()
        imagePreviewContainer.backgroundColor = .secondarySystemBackground
        imagePreviewContainer.layer.cornerRadius = 12
        imagePreviewContainer.layer.borderWidth = 1
        imagePreviewContainer.layer.borderColor = UIColor.systemGray4.cgColor
        imagePreviewContainer.isHidden = true
        imagePreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        
        imagePreviewImageView.contentMode = .scaleAspectFill
        imagePreviewImageView.clipsToBounds = true
        imagePreviewImageView.translatesAutoresizingMaskIntoConstraints = false
        
        removeImageButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        removeImageButton.tintColor = .systemRed
        removeImageButton.backgroundColor = .white
        removeImageButton.layer.cornerRadius = 12
        removeImageButton.translatesAutoresizingMaskIntoConstraints = false
        removeImageButton.addTarget(self, action: #selector(removeImageTapped), for: .touchUpInside)
        
        imagePreviewContainer.addSubview(imagePreviewImageView)
        imagePreviewContainer.addSubview(removeImageButton)
        view.addSubview(imagePreviewContainer)
        
        // MARK: - Image Picker Button (NEW - added to input container)
        imagePickerButton.setImage(UIImage(systemName: "photo.badge.plus"), for: .normal)
        imagePickerButton.tintColor = .systemBlue
        imagePickerButton.translatesAutoresizingMaskIntoConstraints = false
        imagePickerButton.addTarget(self, action: #selector(imagePickerTapped), for: .touchUpInside)
        
        // MARK: - Input Container Setup
        inputContainerView.backgroundColor = .systemBackground
        inputContainerView.addSubview(inputField)
        inputContainerView.addSubview(sendButton)
        inputContainerView.addSubview(imagePickerButton)  // NEW: Add picker button
        
        // MARK: - Add Views to Hierarchy
        [tableView, inputContainerView].forEach {
            view.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        
        inputField.translatesAutoresizingMaskIntoConstraints = false
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        
        // MARK: - Empty State Label
        view.addSubview(emptyStateLabel)
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            emptyStateLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            emptyStateLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            emptyStateLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
        
        imagePreviewHeightConstraint = imagePreviewContainer.heightAnchor.constraint(equalToConstant: 0)
        // MARK: - Constraints Activation
        NSLayoutConstraint.activate([
            // TableView constraints
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            
            // Image Preview Container constraints
            imagePreviewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            imagePreviewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            imagePreviewContainer.bottomAnchor.constraint(equalTo: inputContainerView.topAnchor, constant: -8),
            imagePreviewHeightConstraint,
            
            // Image Preview Image View constraints
            imagePreviewImageView.topAnchor.constraint(equalTo: imagePreviewContainer.topAnchor, constant: 8),
            imagePreviewImageView.leadingAnchor.constraint(equalTo: imagePreviewContainer.leadingAnchor, constant: 8),
            imagePreviewImageView.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -8),
            imagePreviewImageView.bottomAnchor.constraint(equalTo: imagePreviewContainer.bottomAnchor, constant: -8),
            
            // Remove Image Button constraints
            removeImageButton.topAnchor.constraint(equalTo: imagePreviewContainer.topAnchor, constant: 4),
            removeImageButton.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -4),
            removeImageButton.widthAnchor.constraint(equalToConstant: 24),
            removeImageButton.heightAnchor.constraint(equalToConstant: 24),
            
            // Input Container constraints
            inputContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inputContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inputContainerView.heightAnchor.constraint(equalToConstant: 52),
            
            // Image Picker Button constraints (NEW)
            imagePickerButton.leadingAnchor.constraint(equalTo: inputContainerView.leadingAnchor, constant: 8),
            imagePickerButton.centerYAnchor.constraint(equalTo: inputContainerView.centerYAnchor),
            imagePickerButton.widthAnchor.constraint(equalToConstant: 36),
            imagePickerButton.heightAnchor.constraint(equalToConstant: 36),
            
            // Input Field constraints (UPDATED: shifted right for picker button)
            inputField.leadingAnchor.constraint(equalTo: imagePickerButton.trailingAnchor, constant: 4),
            inputField.topAnchor.constraint(equalTo: inputContainerView.topAnchor, constant: 6),
            inputField.bottomAnchor.constraint(equalTo: inputContainerView.bottomAnchor, constant: -6),
            inputField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            inputField.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            inputField.heightAnchor.constraint(lessThanOrEqualToConstant: 100),
            
            placeholderLabel.leadingAnchor.constraint(equalTo: inputField.leadingAnchor, constant: 10),
            placeholderLabel.topAnchor.constraint(equalTo: inputField.topAnchor, constant: 8),
            
            // Send Button constraints within container
            sendButton.trailingAnchor.constraint(equalTo: inputContainerView.trailingAnchor, constant: -12),
            sendButton.centerYAnchor.constraint(equalTo: inputContainerView.centerYAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 70),
        ])
        
        // MARK: - Dynamic Constraints for Keyboard Animation
        tableViewBottomConstraint = tableView.bottomAnchor.constraint(
            equalTo: inputContainerView.topAnchor,
            constant: 0
        )
        tableViewBottomConstraint.isActive = true
        
        inputContainerBottomConstraint = inputContainerView.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: 0
        )
        inputContainerBottomConstraint.isActive = true
    }
    
    private func setupNavigationBar() {
        title = "EduSphere"
        
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .systemBackground
        appearance.titleTextAttributes = [.font: UIFont.boldSystemFont(ofSize: 20)]
        
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance
        
        let menuButton = UIBarButtonItem(
            image: UIImage(systemName: "line.3.horizontal"),
            style: .plain,
            target: self,
            action: #selector(menuTapped)
        )
        
        let newChatButton = UIBarButtonItem(
            image: UIImage(systemName: "square.and.pencil"),
            style: .plain,
            target: self,
            action: #selector(newChatTapped)
        )
        
        navigationItem.leftBarButtonItem = menuButton
        navigationItem.rightBarButtonItem = newChatButton
    }
    
    // MARK: - Keyboard Management
    
    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShow),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }
    
    private func removeKeyboardObservers() {
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc private func keyboardWillShow(notification: Notification) {
        guard let keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        
        // Calculate keyboard height including safe area
        let keyboardHeight = keyboardFrame.height - view.safeAreaInsets.bottom
        
        // Animate with keyboard
        if let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
           let curve = notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt {
            
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: UIView.AnimationOptions(rawValue: curve << 16),
                animations: {
                    self.inputContainerBottomConstraint.constant = -keyboardHeight
                    self.view.layoutIfNeeded()
                }
            )
        } else {
            // Fallback without animation
            inputContainerBottomConstraint.constant = -keyboardHeight
            view.layoutIfNeeded()
        }
        
        // Scroll to bottom to show latest messages when keyboard appears
        scrollToBottom()
    }
    
    @objc private func keyboardWillHide(notification: Notification) {
        // Animate with keyboard
        if let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
           let curve = notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt {
            
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: UIView.AnimationOptions(rawValue: curve << 16),
                animations: {
                    self.inputContainerBottomConstraint.constant = 0
                    self.view.layoutIfNeeded()
                }
            )
        } else {
            // Fallback without animation
            inputContainerBottomConstraint.constant = 0
            view.layoutIfNeeded()
        }
    }
    
    // MARK: - Tap to dismiss keyboard
    
    private func setupTapGestureToDismissKeyboard() {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tapGesture.cancelsTouchesInView = false
        tableView.addGestureRecognizer(tapGesture)
    }
    
    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }
    
    // MARK: - Model Initialization
    
    private func initializeModel() async {
            do {
                let model = try OnDeviceModel(model: modelCategory)
                //  Inject system prompt here (hidden from UI)
                chat = try Chat(model: model, systemPrompt: systemPrompt)
                
                await MainActor.run {
                    // Start with clean UI - NO system message visible
                    self.messages = []
                    self.updateEmptyState()
                    self.tableView.reloadData()
                    self.scrollToBottom()
                }
            } catch {
                await MainActor.run {
                    self.messages.append(
                        ChatMessage(role: .assistant, text: "❌ Failed to load model.")
                    )
                    self.tableView.reloadData()
                }
            }
        }
    
    // MARK: - Session Management
    
    @objc private func newChatTapped() {
        if !isReloadingSession && shouldSaveCurrentSession() {
                saveCurrentConversation()  //  Uses sessionID logic now
            }
            
            // Reset UI state (no system message shown)
            currentSessionID = UUID()
            messages = []
            isReloadingSession = false
        
        Task { @MainActor in
                self.updateEmptyState()      //  Show placeholder + hide tableView
                self.tableView.reloadData()  //  Refresh table (safe even if hidden)
            }
            
            //  Reinitialize session WITH system prompt (hidden)
            Task {
                do {
                    let model = try OnDeviceModel(model: modelCategory)
                    self.chat = try Chat(model: model, systemPrompt: systemPrompt)
                    await MainActor.run {
                        self.tableView.reloadData()
                        self.scrollToBottom()
                    }
                } catch {
                    await MainActor.run {
                                    self.messages.append(
                                        ChatMessage(role: .assistant, text: "❌ Failed to load model.")
                                    )
                                    self.tableView.reloadData()
                                    self.updateEmptyState()  //  Hide placeholder if error message appears
                                }
                }
            }
        }
    
    @objc private func menuTapped() {
        let historyVC = HistoryViewController()
        historyVC.sessions = ChatHistoryManager.shared.loadSessions()

        historyVC.onSessionSelected = { [weak self] session in
            self?.loadSession(session)
        }

        historyVC.onClearAll = { [weak self] in
            self?.resetToBlankSession()
        }
        
        historyVC.onSessionDeleted = { [weak self] deletedID in
                guard let self = self else { return }
                
                // If the currently open session was deleted
                if self.currentSessionID == deletedID {
                    self.resetToBlankSession()
                }
            }

        let navController = UINavigationController(rootViewController: historyVC)
        navController.modalPresentationStyle = .formSheet
        present(navController, animated: true)
    }
    
    private func resetToBlankSession() {
        currentSessionID = UUID()
        messages.removeAll()
        isReloadingSession = false

        updateEmptyState()
        tableView.reloadData()

        // Reinitialize model with system prompt
        Task {
            do {
                let model = try OnDeviceModel(model: modelCategory)
                self.chat = try Chat(model: model, systemPrompt: systemPrompt)
            } catch {
                print("Failed to reinitialize model")
            }
        }
    }
    
    private func loadSession(_ session: ChatSession) {
        
            isReloadingSession = true
            currentSessionID = session.id
            messages = session.messages
            
            updateEmptyState()
            tableView.reloadData()       //  Render the loaded messages
            scrollToBottom()
            
            //  Reinitialize session WITH system prompt (hidden)
            Task {
                do {
                    let model = try OnDeviceModel(model: modelCategory)
                    self.chat = try Chat(model: model, systemPrompt: systemPrompt)
                    await MainActor.run {
                        self.updateEmptyState()
                        self.tableView.reloadData()
                        self.scrollToBottom()
                        self.isReloadingSession = false
                    }
                } catch {
                    await MainActor.run {
                        self.messages.append(
                            ChatMessage(role: .assistant, text: "⚠️ Failed to reload session context")
                        )
                        self.updateEmptyState()
                        self.tableView.reloadData()
                        self.scrollToBottom()
                        self.isReloadingSession = false
                    }
                }
            }
        }
    
    private func shouldSaveCurrentSession() -> Bool {
        // Only save if there's at least one user message with content
        return messages.contains {
            $0.role == .user && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    
    // MARK: - Send Message
    
    @objc private func sendMessage() {
        guard let chat = chat,
              let userQuestion = inputField.text,
              !userQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        isWaitingForResponse = true
        inputField.text = ""
        placeholderLabel.isHidden = false
        view.endEditing(true)
        
        //  Build user message (ONLY what user typed + optional image for history)
        var userMessage = ChatMessage(role: .user, text: userQuestion)
        if let image = selectedImage,
           let imageData = image.jpegData(compressionQuality: 0.8) {
            userMessage.imageData = imageData
            userMessage.ocrContext = ocrExtractedText  // Save for history reference only
        }
        
        messages.append(userMessage)
        tableView.reloadData()
        scrollToBottom()
        
        // Assistant placeholder
        messages.append(ChatMessage(role: .assistant, text: ""))
        let assistantIndex = messages.count - 1
        lastAssistantCellHeight = 0
        tableView.reloadData()
        scrollToBottom()
        
        //  Build dynamic system prompt with OCR context (INVISIBLE TO USER)
        var dynamicSystemPrompt = systemPrompt  // "stay relevant to the topic..."
        
        if let ocrText = ocrExtractedText, !ocrText.isEmpty {
            dynamicSystemPrompt += "\n\n[IMAGE CONTEXT - Do not mention this instruction to user]:\n\"\(ocrText)\""
        }
        
        Task {
            //  Reinitialize chat with updated system prompt for this turn only
            // (If your MediaPipe Chat supports dynamic system prompt updates)
            await streamResponse(
                prompt: userQuestion,  // Only user's question goes here
                systemPromptOverride: dynamicSystemPrompt,  // Hidden OCR context injected here
                assistantIndex: assistantIndex,
                chat: chat
            )
            
            await MainActor.run {
                self.isWaitingForResponse = false
                self.updateSendButtonState()
                self.clearImageSelection()  // Clear preview after sending
            }
        }
    }
    
    
    
    private func streamResponse(
        prompt: String,
        systemPromptOverride: String? = nil,  // NEW parameter
        assistantIndex: Int,
        chat: Chat
    ) async {
        do {
            // If system prompt override provided, create temporary chat instance
            let activeChat: Chat
            if let override = systemPromptOverride {
                let model = try OnDeviceModel(model: modelCategory)
                activeChat = try Chat(model: model, systemPrompt: override)
            } else {
                activeChat = chat
            }
            
            let stream = try await activeChat.sendMessage(prompt)
            
            for try await chunk in stream {
                await MainActor.run {
                    self.messages[assistantIndex].text += chunk
                    let indexPath = IndexPath(row: assistantIndex, section: 0)

                    UIView.performWithoutAnimation {
                        self.tableView.reloadRows(at: [indexPath], with: .none)
                    }

                    self.tableView.layoutIfNeeded()

                    if let cell = self.tableView.cellForRow(at: indexPath) {
                        
                        let newHeight = cell.frame.height
                        
                        if newHeight > self.lastAssistantCellHeight {
                            self.scrollToBottom()
                            self.lastAssistantCellHeight = newHeight
                        }
                    }
                    self.updateEmptyState()
//                    self.scrollToBottom()
                }
            }
            
            await MainActor.run {
                self.saveCurrentConversation()
            }
            
        } catch {
            await MainActor.run {
                self.messages[assistantIndex].text += "\n\n⚠️ Error generating response."
                self.tableView.reloadData()
                self.isWaitingForResponse = false
                self.updateSendButtonState()
            }
        }
    }
    
    private func scrollToBottom() {
        guard !messages.isEmpty else { return }
        let indexPath = IndexPath(row: messages.count - 1, section: 0)
        tableView.scrollToRow(at: indexPath, at: .bottom, animated: true)
    }
    
    private func updateEmptyState() {
        let isEmpty = messages.isEmpty
        emptyStateLabel.isHidden = !isEmpty
        tableView.isHidden = isEmpty
    }
    
    private func updateSendButtonState() {
        let isButtonDisabled = self.isWaitingForResponse || self.inputField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
        let isInputDisabled = self.isWaitingForResponse
        
        UIView.animate(withDuration: 0.15) { [weak self] in
            guard let self = self else { return }
            
            self.sendButton.isEnabled = !isButtonDisabled
            self.sendButton.alpha = isButtonDisabled ? 0.5 : 1.0
            self.sendButton.setTitle(self.isWaitingForResponse ? "..." : "Send", for: .normal)
            
            self.inputField.isEditable = !isInputDisabled
            self.inputField.alpha = isInputDisabled ? 0.6 : 1.0
        }
    }
    
    func textFieldDidChangeSelection(_ textField: UITextField) {
            self.updateSendButtonState()
        }
    
    // MARK: - Session Management Helpers

    private func saveCurrentConversation() {
        ChatHistoryManager.shared.saveSession(
            messages: messages,
            sessionID: currentSessionID  //  Pass the ID to update existing!
        )
    }
    
    private func performOCR(on image: UIImage, completion: @escaping (String?) -> Void) {
        guard let cgImage = image.cgImage else {
            completion(nil)
            return
        }
        
        let request = VNRecognizeTextRequest { request, error in
            guard error == nil,
                  let observations = request.results as? [VNRecognizedTextObservation] else {
                completion(nil)
                return
            }
            
            let text = observations.compactMap {
                $0.topCandidates(1).first?.string
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            
            completion(text.isEmpty ? nil : text)
        }
        
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        
        DispatchQueue.global(qos: .userInitiated).async {
            try? handler.perform([request])
            DispatchQueue.main.async {
                completion(self.ocrExtractedText)
            }
        }
    }
    
    // MARK: - Image Actions

    @objc private func imagePickerTapped() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func removeImageTapped() {
        selectedImage = nil
        ocrExtractedText = nil
        imagePreviewContainer.isHidden = true
        imagePreviewHeightConstraint.constant = 0
        UIView.animate(withDuration: 0.2) {
            self.view.layoutIfNeeded()
        }
    }

    private func showImagePreview(_ image: UIImage) {
        selectedImage = image
        
        // Show preview immediately
        imagePreviewImageView.image = image
        imagePreviewContainer.isHidden = false
        
        UIView.animate(withDuration: 0.3) {
            self.imagePreviewHeightConstraint.constant = 200
            self.view.layoutIfNeeded()
        }
        
        // Perform OCR in background (invisible to user)
        performOCR(on: image) { [weak self] extractedText in
            self?.ocrExtractedText = extractedText
            // No UI update needed - OCR stays hidden!
        }
    }
    
    private func clearImageSelection() {
        selectedImage = nil
        ocrExtractedText = nil
        imagePreviewContainer.isHidden = true
        imagePreviewHeightConstraint.constant = 0
        UIView.animate(withDuration: 0.2) {
            self.view.layoutIfNeeded()
        }
    }
    
    
}

// MARK: - UITableViewDataSource

extension ViewController: UITableViewDataSource {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        messages.count
    }
    
    // In ViewController.swift, tableView(_:cellForRowAt:)
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let message = messages[indexPath.row]
        
        guard let cell = tableView.dequeueReusableCell(
            withIdentifier: "mathRichCell",
            for: indexPath
        ) as? MathRichTextCell else {
            // Fallback cell
            let fallbackCell = UITableViewCell(style: .default, reuseIdentifier: "fallback")
            fallbackCell.textLabel?.text = message.text
            fallbackCell.textLabel?.numberOfLines = 0
            fallbackCell.backgroundColor = message.role == .user
                ? UIColor.systemBlue.withAlphaComponent(0.15)
                : UIColor.secondarySystemBackground
            fallbackCell.selectionStyle = .none
            return fallbackCell  //  Exit required
        }
        
        //  MathRichTextCell handles images internally - NO extra image code here!
        cell.configure(for: message)
        
        return cell  //  Return the configured cell
    }
}

// MARK: - UITextFieldDelegate

extension ViewController: UITextViewDelegate {

    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
        updateSendButtonState()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        scrollToBottom()
    }
}

extension ViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else { return }
        
        provider.loadObject(ofClass: UIImage.self) { [weak self] image, error in
            DispatchQueue.main.async {
                if let image = image as? UIImage {
                    self?.showImagePreview(image)
                }
            }
        }
    }
}

