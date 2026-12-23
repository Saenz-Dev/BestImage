import SwiftUI
import PhotosUI

struct ContentView: View {
    @StateObject private var model = PhotoModel()
    @State private var showCamera = false
    @State private var showSettings = false
    @State private var showOriginal = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var scale = 2
    @State private var apiKey = Keychain.load()
    @AppStorage("useClaude") private var useClaude = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                photoArea
                if !model.message.isEmpty {
                    Text(model.message).font(.footnote).multilineTextAlignment(.center)
                }
                if model.original != nil { controls }
                sourceButtons
            }
            .padding()
            .navigationTitle("Foto Nítida")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { model.load($0) }.ignoresSafeArea()
            }
            .sheet(isPresented: $showSettings) { settings }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        model.load(image)
                    } else {
                        model.message = "No se pudo abrir esa foto."
                    }
                    pickerItem = nil
                }
            }
        }
    }

    @ViewBuilder private var photoArea: some View {
        if let original = model.original {
            ZoomableImage(image: showOriginal ? original : (model.improved ?? original))
                .overlay {
                    if model.isWorking {
                        VStack(spacing: 10) {
                            if let p = model.progress { ProgressView(value: p) } else { ProgressView() }
                            Text(model.status ?? "")
                        }
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .padding()
                    }
                }
        } else {
            ContentUnavailableView("Toma una foto", systemImage: "camera",
                                   description: Text("Luego podrás mejorar su resolución y color."))
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Resolución", selection: $scale) {
                Text("Limpiar 1×").tag(1)
                Text("2×").tag(2)
                Text("4×").tag(4)
            }
            .pickerStyle(.segmented)

            Toggle("Ajustar luz y color con Claude", isOn: $useClaude)

            Button {
                if useClaude && apiKey.isEmpty { showSettings = true; return }
                Task { await model.enhance(scale: scale, useClaude: useClaude, apiKey: apiKey) }
            } label: {
                Label("Mejorar", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            if model.improved != nil {
                HStack {
                    Toggle("Ver original", isOn: $showOriginal).toggleStyle(.button)
                    Spacer()
                    Button("Guardar en Fotos") { Task { await model.save() } }
                        .buttonStyle(.bordered)
                }
            }
        }
        .disabled(model.isWorking)
    }

    private var sourceButtons: some View {
        HStack {
            Button {
                showOriginal = false
                showCamera = true
            } label: {
                Label("Cámara", systemImage: "camera.fill").frame(maxWidth: .infinity)
            }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))

            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Galería", systemImage: "photo").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(model.isWorking)
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Clave de API de Anthropic", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Se guarda en el llavero del iPhone. Al usar Claude, una copia reducida de la foto se envía a Anthropic.")
                }
            }
            .navigationTitle("Ajustes")
            .toolbar {
                Button("Listo") {
                    apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    Keychain.save(apiKey)
                    showSettings = false
                }
            }
        }
    }
}
