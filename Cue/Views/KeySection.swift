import SwiftUI

/// The user's own OpenAI key in Settings, on the phone and the Mac: a field for one until there is one, taken once it is
/// left (Return, the sheet's ✓, a tap elsewhere), and then only that it is saved, and a way to remove it. The field used
/// to hold the key itself and save every change to it as it was made: a letter typed into it by mistake changed the key
/// on every one of the user's devices at once (found 2026-12-22).
struct KeySection: View {
    @State private var saved = APIKeyStore.hasOpenAIKey
    @State private var typed = ""
    @State private var removing = false
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            if saved {
                LabeledContent("Key", value: String(localized: "Saved"))
            } else {
                SecureField("Key", text: $typed, prompt: Text("sk-…"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    // The caret in the text's own colour, as in the wall's field.
                    .tint(Color.primary)
                    .focused($focused)
                    .onSubmit(save)
                    .onChange(of: focused) { if !focused { save() } }
                    .onDisappear(perform: save)
            }
        } header: {
            Text("OpenAI API Key")
        } footer: {
            Text("It’s kept in your iCloud Keychain, so your other devices have it too, and only sent to OpenAI.")
        }
        if saved {
            Section {
                Button("Remove Key", role: .destructive) { removing = true }
                    .confirmationDialog("Remove Key?", isPresented: $removing) {
                        Button("Remove Key", role: .destructive) {
                            APIKeyStore.setOpenAIKey("")
                            saved = false
                        }
                    } message: {
                        Text("It will be removed from all your devices.")
                    }
            }
        }
    }

    private func save() {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        APIKeyStore.setOpenAIKey(key)
        typed = ""
        saved = true
        // Cards that waited for a key are written now.
        WallAdding.takeUpAll()
    }
}
