import SwiftUI

// Design's Brand group: the church's colours and fonts, which new themes, lower thirds, message styles and Claude's
// graphics start from, and the logo Clear to logo shows.

/// A card in the brand's colours and fonts: a heading, a line of body words and the accent's rule, on the dark.
struct BrandSample: View {
    var brand: Brand

    var body: some View {
        let dark = brand.dark?.color ?? Color(red: 0.1, green: 0.1, blue: 0.12)
        let light = brand.light?.color ?? .white
        VStack(alignment: .leading, spacing: 10) {
            Text("WELCOME").font(BrandPage.font(brand.headingFont ?? brand.bodyFont, size: 14)).tracking(2)
                .foregroundStyle(brand.accent?.color ?? light.opacity(0.7))
            Text("Christmas Carol Service").font(BrandPage.font(brand.headingFont ?? brand.bodyFont, size: 30))
                .foregroundStyle(light).lineLimit(1).minimumScaleFactor(0.4)
            Rectangle().fill(brand.accent?.color ?? light.opacity(0.4)).frame(width: 64, height: 4)
            Text("Sunday at 6pm. Everyone welcome.").font(BrandPage.font(brand.bodyFont ?? brand.headingFont, size: 17))
                .foregroundStyle(light.opacity(0.9)).lineLimit(2).minimumScaleFactor(0.5)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(dark)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
        .accessibilityLabel("Sample in the brand's colours and fonts")
    }
}

/// Design › Brand › Colours and fonts.
struct BrandPage: View {
    var store = Store.shared
    @Environment(\.columnWidths) private var columns

    private var brand: Binding<Brand> { store.showBinding.brand }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Brand").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                    Text("Colours and fonts").font(Signal.sans(20, .bold))
                    Text("New themes, lower thirds and message styles start from these, and so do the graphics Claude draws when no palette is named. Changing them leaves what is already made alone.")
                        .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                }
                BrandSample(brand: store.show.brand).frame(maxWidth: 640).frame(maxWidth: .infinity, alignment: .leading)
                if !store.show.brand.allColors.isEmpty {
                    Caps("Every colour")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(store.show.brand.allColors) { c in
                            VStack(alignment: .leading, spacing: 3) {
                                RoundedRectangle(cornerRadius: 4).fill(c.color.color).frame(height: 34)
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
                                Text(c.name).font(Signal.sans(11, .semibold)).lineLimit(1)
                                Text(c.color.hexString).font(Signal.mono(10)).foregroundStyle(Signal.inkSubtle)
                            }
                            .help("\(c.name) \(c.color.hexString)")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Caps("Main colours")
                        colorRow("Accent", "Edges, rules and highlights", brand.accent)
                        colorRow("Dark", "Backgrounds and bars", brand.dark)
                        colorRow("Light", "Words", brand.light)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Caps("Fonts")
                        fontRow("Headings", "Titles and a lower third's first line", brand.headingFont)
                        fontRow("Body", "Lyrics, scripture, messages and second lines", brand.bodyFont)
                    }
                    swatches
                }
                .padding(16)
            }
            .frame(width: columns.right)
            .background(Signal.surface)
        }
    }

    private func colorRow(_ title: String, _ what: String, _ c: Binding<RGBA?>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Signal.sans(12, .semibold))
                Text(what).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
            }
            Spacer()
            if let v = c.wrappedValue {
                Text(v.hexString).font(Signal.mono(11)).foregroundStyle(Signal.inkMuted)
                ColorPicker(title, selection: Binding(get: { v.color }, set: { c.wrappedValue = RGBA($0) }), supportsOpacity: false).labelsHidden()
                Button { c.wrappedValue = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                    .foregroundStyle(Signal.inkSubtle).help("No \(title.lowercased()) colour: new things keep the app's own")
            } else {
                PillButton(title: "Set") { c.wrappedValue = title == "Light" ? .white : title == "Dark" ? .midnight : .refresh }
                    .help("Give the brand a \(title.lowercased()) colour")
            }
        }
    }

    private func fontRow(_ title: String, _ what: String, _ f: Binding<BrandFont?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Signal.sans(12, .semibold))
                    Text(what).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
                }
                Spacer()
                if f.wrappedValue != nil {
                    Button { f.wrappedValue = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                        .foregroundStyle(Signal.inkSubtle).help("No \(title.lowercased()) font: new things keep the app's own")
                }
            }
            if let v = f.wrappedValue {
                Picker("Font", selection: Binding(get: { v.family }, set: { f.wrappedValue?.family = $0 })) {
                    ForEach(TextStyleEditor.choices(for: v.family), id: \.self) { Text(TextStyleEditor.label($0)).tag($0) }
                }
                Picker("Weight", selection: Binding(get: { v.weight }, set: { f.wrappedValue?.weight = $0 })) {
                    ForEach([100, 200, 300, 400, 500, 600, 700, 800, 900], id: \.self) { Text(ThemeTextInspector.weightName($0)).tag($0) }
                }
                Text("The quick brown fox").font(Self.font(v, size: 18)).lineLimit(1)
                if !v.installed {
                    Text("\(v.family) isn't on this Mac, so things made here use the app's font until it is installed.")
                        .font(Signal.sans(10)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                PillButton(title: "Choose a font") { f.wrappedValue = BrandFont(family: TextStyleEditor.defaultFamily, weight: title == "Headings" ? 800 : 500) }
            }
        }
    }

    private var swatches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps("More colours")
            Text("The brand's other colours, by name, for picking in themes, lower thirds and styles.")
                .font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            ForEach(brand.swatches) { $s in
                HStack(spacing: 6) {
                    ColorPicker(s.name, selection: Binding(get: { s.color.color }, set: { s.color = RGBA($0) }), supportsOpacity: false).labelsHidden()
                    TextField("Name", text: $s.name).textFieldStyle(.roundedBorder)
                    Text(s.color.hexString).font(Signal.mono(10)).foregroundStyle(Signal.inkSubtle)
                    Button { store.editShow { $0.brand.swatches.removeAll { $0.id == s.id } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Signal.inkSubtle).help("Remove \(s.name)")
                }
            }
            PillButton(title: "Add a colour") {
                store.editShow { $0.brand.swatches.append(BrandColor(name: "Colour \($0.brand.swatches.count + 1)", color: .grey)) }
            }
        }
    }

    /// A SwiftUI font for a brand font, falling back to the system font when the family isn't installed.
    static func font(_ f: BrandFont?, size: CGFloat) -> Font {
        guard let f, let ns = Designer.brandFont(f, weight: f.weight, size) else { return .system(size: size, weight: .bold) }
        return Font(ns)
    }
}

/// Design › Brand › Logo: what Clear to logo (F12) puts on the media layer.
struct LogoPage: View {
    var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Brand").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                Text("Logo").font(Signal.sans(20, .bold))
                Text("Clear to logo (F12, or a macro) clears the words and shows this on the media layer of every screen whose look shows media.")
                    .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            if let logo = store.show.logo {
                Group {
                    if logo.kind == .image, let img = NSImage(contentsOfFile: logo.path) {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: logo.kind == .video ? "film" : "photo").font(.system(size: 40)).foregroundStyle(Signal.inkSubtle)
                    }
                }
                .frame(maxWidth: 480, maxHeight: 270)
                .padding(12)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
                Text(logo.name).font(Signal.sans(13, .semibold))
                Text(logo.path).font(Signal.mono(10)).foregroundStyle(Signal.inkSubtle).lineLimit(2).textSelection(.enabled)
            } else {
                Text("No logo yet. Clear to logo clears to black until one is chosen.").foregroundStyle(Signal.inkMuted)
            }
            HStack(spacing: 8) {
                PillButton(title: store.show.logo == nil ? "Choose…" : "Change…") {
                    if let p = pickFile(), let m = MediaRef.from(url: URL(fileURLWithPath: p)) { store.editShow { $0.logo = m } }
                }
                .help("A picture or video for Clear to logo")
                if store.show.logo != nil {
                    PillButton(title: "Remove") { store.editShow { $0.logo = nil } }.help("No logo: Clear to logo clears to black")
                }
            }
            Text("A picture in the media bin can also be made the logo from its right-click menu, Use as logo.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
