import SwiftUI

// Design's Brand group: the church's colours and fonts, which new themes, lower thirds, message styles and Claude's
// graphics start from, and the logo Clear to logo shows.

/// A card in the brand's colours and fonts: a heading, a line of body words and the accent's rule, on the dark.
/// It is laid out for a 640-point card and scales with the width it is given, so it can fill a column.
struct BrandSample: View {
    var brand: Brand

    var body: some View {
        let dark = brand.dark?.color ?? Color(red: 0.1, green: 0.1, blue: 0.12)
        let light = brand.light?.color ?? .white
        GeometryReader { g in
            let k = max(0.5, g.size.width / 640)
            VStack(alignment: .leading, spacing: 10 * k) {
                Spacer(minLength: 0)
                Text("WELCOME").font(BrandPage.font(brand.headingFont ?? brand.bodyFont, size: 14 * k)).tracking(2 * k)
                    .foregroundStyle(brand.accent?.color ?? light.opacity(0.7))
                Text("Christmas Carol Service").font(BrandPage.font(brand.headingFont ?? brand.bodyFont, size: 34 * k))
                    .foregroundStyle(light).lineLimit(1).minimumScaleFactor(0.4)
                Rectangle().fill(brand.accent?.color ?? light.opacity(0.4)).frame(width: 64 * k, height: 4 * k)
                Text("Sunday at 6pm. Everyone welcome.").font(BrandPage.font(brand.bodyFont ?? brand.headingFont, size: 18 * k))
                    .foregroundStyle(light.opacity(0.9)).lineLimit(2).minimumScaleFactor(0.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 44 * k)
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(dark)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Signal.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample in the brand's colours and fonts")
    }
}

/// Design › Brand › Colours and fonts. The centre shows a sample in the brand; the inspector edits it, with the
/// brand's other colours in a list where one is picked and edited at a time.
struct BrandPage: View {
    var store = Store.shared
    @Environment(\.columnWidths) private var columns
    @State private var picked: BrandColor.ID?

    private var brand: Binding<Brand> { store.showBinding.brand }
    /// The colour the More colours list has picked: the first one until another is picked.
    private var pickedID: BrandColor.ID? { Self.pick(picked, in: store.show.brand.swatches.map(\.id)) }

    /// The colour a list shows picked: the one asked for while it exists, else the first.
    static func pick(_ wanted: BrandColor.ID?, in ids: [BrandColor.ID]) -> BrandColor.ID? {
        if let wanted, ids.contains(wanted) { return wanted }
        return ids.first
    }

    /// The pick after the colour at `index` was removed from a list that now holds `rest`: its neighbour.
    static func pickAfterRemoving(at index: Int, rest: [BrandColor.ID]) -> BrandColor.ID? {
        rest.isEmpty ? nil : rest[min(index, rest.count - 1)]
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Brand").font(Signal.sans(12, .semibold)).foregroundStyle(Signal.accent)
                    Text("Colours and fonts").font(Signal.sans(20, .bold))
                }
                BrandSample(brand: store.show.brand).frame(maxWidth: 960)
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    group("Main colours") {
                        colorRow("Accent", brand.accent, start: .refresh)
                        colorRow("Dark", brand.dark, start: .midnight)
                        colorRow("Light", brand.light, start: .white)
                    }
                    group("Heading font") { fontRows("Heading", brand.headingFont, weight: 800) }
                    group("Body font") { fontRows("Body", brand.bodyFont, weight: 500) }
                    moreColours
                }
                .padding(16)
            }
            .frame(width: columns.right)
            .background(Signal.surface)
        }
    }

    /// An inspector group: a heading over label-and-control rows whose labels line up.
    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Caps(title)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) { rows() }
        }
    }

    private func label(_ s: String) -> some View {
        Text(s).foregroundStyle(Signal.inkMuted).gridColumnAlignment(.leading)
    }

    private func colorRow(_ title: String, _ c: Binding<RGBA?>, start: RGBA) -> some View {
        GridRow {
            label(title)
            HStack(spacing: 8) {
                if let v = c.wrappedValue {
                    ColorPicker(title, selection: Binding(get: { v.color }, set: { c.wrappedValue = RGBA($0) }), supportsOpacity: false)
                        .labelsHidden()
                    Text(v.hexString).font(Signal.mono(11)).foregroundStyle(Signal.inkMuted).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button { c.wrappedValue = nil } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain)
                        .foregroundStyle(Signal.inkSubtle)
                        .help("No \(title.lowercased()) colour: new things keep the app's own")
                        .accessibilityLabel("Remove the \(title.lowercased()) colour")
                } else {
                    PillButton(title: "Set") { c.wrappedValue = start }.help("Give the brand a \(title.lowercased()) colour")
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// Font and Weight rows. The Font menu's first choice, the app's own, clears the brand font.
    @ViewBuilder private func fontRows(_ title: String, _ f: Binding<BrandFont?>, weight: Int) -> some View {
        let family = f.wrappedValue?.family ?? ""
        GridRow {
            label("Font")
            Picker("\(title) font", selection: Binding(get: { family }, set: { new in
                if new.isEmpty { f.wrappedValue = nil }
                else if f.wrappedValue == nil { f.wrappedValue = BrandFont(family: new, weight: weight) }
                else { f.wrappedValue?.family = new }
            })) {
                Text("The app's own").tag("")
                Divider()
                ForEach(family.isEmpty ? TextStyleEditor.families : TextStyleEditor.choices(for: family), id: \.self) {
                    Text(TextStyleEditor.label($0)).tag($0)
                }
            }
            .labelsHidden()
        }
        if let v = f.wrappedValue {
            GridRow {
                label("Weight")
                Picker("\(title) weight", selection: Binding(get: { v.weight }, set: { f.wrappedValue?.weight = $0 })) {
                    ForEach([100, 200, 300, 400, 500, 600, 700, 800, 900], id: \.self) { Text(ThemeTextInspector.weightName($0)).tag($0) }
                }
                .labelsHidden()
            }
            if !v.installed {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Label("Not on this Mac. The app's font is used until it's installed.", systemImage: "exclamationmark.triangle.fill")
                        .font(Signal.sans(11)).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The brand's other colours: a list to pick one from, + and − under it, and the picked one's name and colour.
    private var moreColours: some View {
        let swatches = store.show.brand.swatches
        return VStack(alignment: .leading, spacing: 8) {
            Caps("More colours")
            VStack(spacing: 0) {
                List(selection: Binding(get: { pickedID }, set: { picked = $0 })) {
                    ForEach(swatches) { s in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(s.color.color).frame(width: 14, height: 14)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Signal.line))
                            Text(s.name).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(s.color.hexString).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle)
                        }
                        .tag(s.id)
                        .accessibilityElement(children: .combine)
                        .contextMenu {
                            Button("Remove \(s.name)", role: .destructive) { remove(s.id) }
                        }
                    }
                    .onMove { from, to in store.editShow { $0.brand.swatches.move(fromOffsets: from, toOffset: to) } }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: false))
                .onDeleteCommand { remove() }
                .frame(height: 188)
                .overlay { if swatches.isEmpty { Text("None").foregroundStyle(Signal.inkSubtle) } }
                HStack(spacing: 0) {
                    Button { add() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        .help("Add a colour").accessibilityLabel("Add a colour")
                    Divider().frame(height: 14)
                    Button { remove() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .disabled(pickedID == nil)
                        .help("Remove the picked colour").accessibilityLabel("Remove the picked colour")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(.top, 4)
            }
            if let id = pickedID, let i = swatches.firstIndex(where: { $0.id == id }) {
                let s = brand.swatches[i]
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        label("Name")
                        TextField("Name", text: s.name).textFieldStyle(.roundedBorder).labelsHidden()
                    }
                    GridRow {
                        label("Colour")
                        HStack(spacing: 8) {
                            ColorPicker(s.wrappedValue.name, selection: Binding(get: { s.wrappedValue.color.color }, set: { s.wrappedValue.color = RGBA($0) }),
                                        supportsOpacity: false).labelsHidden()
                            Text(s.wrappedValue.color.hexString).font(Signal.mono(11)).foregroundStyle(Signal.inkMuted).textSelection(.enabled)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func add() {
        let c = BrandColor(name: "Colour \(store.show.brand.swatches.count + 1)", color: .grey)
        store.editShow { $0.brand.swatches.append(c) }
        picked = c.id
    }

    private func remove(_ which: BrandColor.ID? = nil) {
        guard let id = which ?? pickedID, let i = store.show.brand.swatches.firstIndex(where: { $0.id == id }) else { return }
        let wasPicked = id == pickedID
        store.editShow { $0.brand.swatches.remove(at: i) }
        // Removing the picked colour hands the pick to its neighbour, so − can be pressed again.
        guard wasPicked else { return }
        picked = Self.pickAfterRemoving(at: i, rest: store.show.brand.swatches.map(\.id))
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
                Text(logo.path).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(logo.path)
            } else {
                Text("No logo").foregroundStyle(Signal.inkMuted)
            }
            HStack(spacing: 8) {
                PillButton(title: store.show.logo == nil ? "Choose…" : "Change…") {
                    if let p = pickFile(), let m = MediaRef.from(url: URL(fileURLWithPath: p)) { store.editShow { $0.logo = m } }
                }
                .help("A picture or video for Clear to logo (F12). A picture in the media bin can also be made the logo from its right-click menu.")
                if store.show.logo != nil {
                    PillButton(title: "Remove") { store.editShow { $0.logo = nil } }.help("No logo: Clear to logo clears to black")
                }
            }
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
