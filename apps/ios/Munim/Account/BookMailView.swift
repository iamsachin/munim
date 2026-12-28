import SwiftUI

/// Where books are mailed to, and who may send them: the web's card of the same name.
struct BookMailView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var mail: Api.BookMailOut?
    @State private var address = ""
    @State private var senders = ""
    @State private var refused: String?
    @State private var busy = false
    @FocusState private var typing: Typed?

    private enum Typed { case address, senders }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let mail {
                    if mail.can { form(mail) } else {
                        Text("Mail a book to Munim and it is put on your shelf. This needs a Resend key, which is set where Munim is installed: see “Books by mail” in the README.").foregroundStyle(theme.mute)
                    }
                } else if let refused {
                    Problem(reason: refused) { await load() }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.sans(16))
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .readable()
        .navigationTitle("Books by mail")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private func form(_ mail: Api.BookMailOut) -> some View {
        Text("Mail an EPUB, MOBI or AZW3 file to this address and it is put on your shelf.").foregroundStyle(theme.mute)
        Field(label: "Address for books", hint: mail.domain.isEmpty ? "At the domain Resend receives your mail for." : "Any name you like at \(mail.domain), but not the one for newsletters.") {
            TextField("", text: $address).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing, equals: .address).modifier(MunimField(focused: typing == .address)).accessibilityLabel("Address for books")
        }
        Field(label: "Addresses you send from", hint: "Mail from anyone else is not read. Put a space between two.") {
            TextField("", text: $senders, axis: .vertical).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing, equals: .senders).modifier(MunimField(focused: typing == .senders)).accessibilityLabel("Addresses you send from")
        }
        if let refused { StatusLine(text: refused, bad: true) } else if !mail.problem.isEmpty { StatusLine(text: "The last book mailed: \(mail.problem)", bad: true) }
        Button("Save addresses") { save() }.buttonStyle(MunimButton()).disabled(busy)
    }

    private func load() async {
        refused = nil
        await reader.call(or: { refused = $0 }) { took(try await $0.readerBookApiBookMail().ok.body.json) }
    }

    private func took(_ now: Api.BookMailOut) {
        (mail, address, senders) = (now, now.address, now.senders.joined(separator: " "))
    }

    private func save() {
        (refused, busy, typing) = (nil, true, nil)
        let from = senders.split { " ,;\n\t".contains($0) }.map(String.init)
        Task {
            defer { busy = false }
            await reader.call(or: { refused = $0 }) { api in
                took(try await api.readerBookApiSetBookMail(body: .json(.init(address: address.trimmingCharacters(in: .whitespaces), senders: from))).ok.body.json)
                reader.say(address.isEmpty ? "Books by mail is off" : "Books can now be mailed to \(address)")
            }
        }
    }
}
