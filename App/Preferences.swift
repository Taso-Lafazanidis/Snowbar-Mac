import SwiftUI
struct Preferences:View {
    @Bindable var model:Store
    @State private var query = ""
    @State private var epicOnly=false
    @State private var creating = false
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var ink:Ink { Ink(dark:(model.options.theme.scheme ?? scheme) == .dark,contrast:contrast == .increased) }
    var body:some View {
        VStack(spacing:4) {
            Picker("Section",selection:$model.settingsTab) {
                Text("Mountains").tag(0)
                Text("General").tag(1)
                Text("Data").tag(2)
                Text("Trail reports").tag(3)
                Text("Alerts").tag(4)
            }.labelsHidden().pickerStyle(.segmented).tint(ink.dark ? ink.control:Color.accentColor).padding(.horizontal,14)
            if model.settingsTab == 0 { resorts }
            else if model.settingsTab == 1 { general }
            else if model.settingsTab == 2 { dataView }
            else if model.settingsTab == 4 { AlertPreferences(model:model).id(model.options.metric) }
            else { trailSettings }
        }.padding(16).frame(width:544,height:536)
            .background(ink.background)
            .tint(ink.dark ? ink.accent:Color.accentColor)
            .environment(\.colorScheme,model.options.theme.scheme ?? scheme)
    }
    var trailSettings:some View {
        Form {
            Section("Offline trail maps") {
                Text("All presets include offline maps, including 37 US Epic Pass destinations and Whistler Blackcomb in Canada. For a custom mountain, select a nearby mapped ski area beneath its forecast.")
                Link("OpenSkiData · map licenses and credits",destination:URL(string:"https://openskidata.org/#license")!)
            }
            Section("Trail and grooming status") {
                Toggle("Show trail status",isOn:Binding(get:{model.trails.enabled},set:{model.trails.enabled=$0}))
                Text("Opening a mountain’s map asks Snowbar’s server for that mountain’s latest status. No account or key is needed, and only the mountain’s name is sent. Reports come from a third party and coverage varies.")
                Text("Only unique trail-name matches with reports from today under six hours old are shown. Check resort signage and the official report before riding.").font(.caption)
            }
        }.formStyle(.grouped).scrollContentBackground(ink.dark ? .hidden:.automatic)
    }
    var general:some View {
            Form {
                Section("Menu bar") {
                    Picker("Show",selection:$model.options.label) {
                        ForEach(BarLabel.allCases,id:\.self) { x in Text(x.rawValue).tag(x) }
                    }
                    Text("The snowflake and mountain show predicted snowfall at your home summit over the next 24 hours.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Open on hover",isOn:$model.options.hover)
                    Picker("Hover delay",selection:$model.options.delay) {
                        ForEach([250,300,350],id:\.self) { Text("\($0) ms").tag($0) }
                    }.disabled(!model.hover)
                    Toggle("Remember last selected resort",isOn:$model.options.remember)
                }
                Section("General") {
                    Picker("Units",selection:$model.options.metric) { Text("US · in, °F, mph").tag(false); Text("Metric · cm, °C, km/h").tag(true) }
                    Picker("Appearance",selection:$model.options.theme) {
                        ForEach(Theme.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Refresh forecasts",selection:$model.options.interval) {
                        ForEach([30,45,60],id:\.self) { Text("Every \($0) minutes").tag($0) }
                    }
                    Toggle("Launch at login",isOn:Binding(get:{model.login},set:{ value in model.setLogin(value) }))
                    if let message = model.loginMessage { Text(message).foregroundStyle(.secondary).font(.caption) }
                }
            }.formStyle(.grouped).scrollContentBackground(ink.dark ? .hidden:.automatic)
    }
    var dataView:some View {
            Form {
                Section("Weather and privacy") {
                    Text("Snowbar sends mountain coordinates, elevations and forecast parameters to Open-Meteo. Your favorites and preferences stay on this Mac. No location permission or telemetry. Forecasts need no account.")
                    Link("Weather data by Open-Meteo",destination:URL(string:"https://open-meteo.com/")!)
                    Link("CC BY 4.0 · hourly data converted and aggregated",destination:URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
                    Text("Personal, non-commercial use. Forecasts are model estimates. Snowbar opens resort reports and cameras in your browser only when requested.")
                    Text("Catalog locations from XIONIA and Slopeward. Map contributors credited in the source guide.")
                }
                Section("Offline forecasts") {
                    Text("Forecasts older than two hours are flagged as stale. Clearing the cache removes saved forecasts, model comparisons, accuracy records and history for all favorites. Automatic refresh resumes on the next check.")
                    Button("Clear forecast cache (\(model.snapshots.count))") { model.clear() }.disabled(model.snapshots.isEmpty)
                }
            }.formStyle(.grouped).scrollContentBackground(ink.dark ? .hidden:.automatic)
    }
    var resorts:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Favorites").font(.headline)
            Text("The starred mountain supplies the menu bar forecast.").foregroundStyle(.secondary)
            List {
                if model.favorites.isEmpty { Text("Add a resort below to get started.").foregroundStyle(.secondary) }
                ForEach(Array(model.favorites.enumerated()),id:\.element.id) { i,r in
                    HStack {
                        Button { model.makeHome(r) } label:{ Image(systemName:r == model.home ? "star.fill":"star").foregroundStyle(Color.accentColor) }.help("Set as home").accessibilityLabel("Make "+r.name+" home")
                        Text(r.name).lineLimit(1)
                        Spacer()
                        Button { model.move(r,by:-1) } label:{ Image(systemName:"arrow.up") }.disabled(i==0).accessibilityLabel("Move up")
                        Button { model.move(r,by:1) } label:{ Image(systemName:"arrow.down") }.disabled(i+1 == model.favorites.count).accessibilityLabel("Move down")
                        Button { model.remove(r) } label:{ Image(systemName:"minus.circle") }.help("Remove favorite").accessibilityLabel("Remove "+r.name)
                    }.buttonStyle(.borderless).padding(.vertical,3)
                }
            }.frame(height:142).resortList(ink)
            HStack {
                TextField("Search by resort, state or country",text:$query).textFieldStyle(.roundedBorder)
                Toggle("Epic Pass",isOn:$epicOnly).toggleStyle(.button).help("Show 37 US resorts and Whistler Blackcomb in Canada")
                Button("Custom…") { creating = true }
            }
            List {
                let matches=model.catalog.filter{ $0.matches(query,epicOnly:epicOnly) }
                if matches.isEmpty { Text("No resorts found").foregroundStyle(.secondary) }
                ForEach(matches) { r in
                    HStack {
                        Text(r.name).fontWeight(.medium)
                        Text(r.region).foregroundStyle(.secondary)
                        if r.epic != nil { Text(r.id=="telluride" ? "Partner":"Epic").font(.caption2).foregroundStyle(ink.accent) }
                        Spacer()
                        if model.isFavorite(r) { Image(systemName:"checkmark").accessibilityLabel("Added") }
                        else {
                            if model.options.custom.contains(r) {
                                Button("Delete") { model.options.custom.removeAll{$0.id == r.id} }.buttonStyle(.borderless)
                            }
                            Button("Add") { model.add(r) }.buttonStyle(.borderless).accessibilityLabel("Add "+r.name)
                        }
                    }.padding(.vertical,4)
                }
            }.resortList(ink)
        }.padding(14).sheet(isPresented:$creating) { CustomResort(model:model) }
    }
}
private extension View {
    @ViewBuilder func resortList(_ ink:Ink) -> some View {
        if ink.dark {
            scrollContentBackground(.hidden).snowCard(ink)
        } else { self }
    }
}
struct CustomResort:View {
    let model:Store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var region = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var base = ""
    @State private var summit = ""
    @State private var zone = "America/New_York"
    @State private var report = ""
    @State private var camera = ""
    var result:Resort? {
        guard let x = Double(lat), let y = Double(lon),let b = Double(base),let s = Double(summit) else { return nil }
        let r = Resort(id:UUID().uuidString,name:name,region:region.isEmpty ? "Custom":region,latitude:x,longitude:y,base:b,summit:s,zone:zone,report:report.isEmpty ? nil:report,camera:camera.isEmpty ? nil:camera)
        return r.valid ? r:nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Custom mountain").font(.title2.bold())
            Text("Use decimal degrees and elevations in meters. Both forecasts use the same resort point.").foregroundStyle(.secondary)
            Form {
                TextField("Resort",text:$name)
                TextField("Region / country",text:$region)
                TextField("Latitude",text:$lat)
                TextField("Longitude",text:$lon)
                TextField("Base (m)",text:$base)
                TextField("Summit (m)",text:$summit)
                Picker("Time zone",selection:$zone) { ForEach(TimeZone.knownTimeZoneIdentifiers,id:\.self){ Text($0).tag($0) } }
                TextField("Report URL",text:$report,prompt:Text("Optional · https://"))
                TextField("Webcam URL",text:$camera,prompt:Text("Optional · https://"))
            }.textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("Add favorite") { if let r = result { model.add(r); dismiss() } }.disabled(result == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:440)
    }
}

private struct AlertPreferences: View {
    let model: Store
    @State private var testLevel = 2
    @State private var amounts: [String] = []
    @State private var messages: [String] = []
    private var alerts: SnowAlerts { model.alerts }
    private var scale: Double { model.options.metric ? 1 : 2.54 }

    private func load(_ tiers: [SnowTier]) {
        amounts = tiers.map { ($0.cm / scale).formatted(.number.grouping(.never).precision(.fractionLength(0...4))) }
        messages = tiers.map(\.message)
    }

    private var draft: [SnowTier] {
        zip(amounts,messages).map { text, message in
            let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
            return SnowTier(cm: value * scale, message: message.trimmingCharacters(in: .whitespaces))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Toggle(isOn: Binding(get: { alerts.enabled }, set: { alerts.enable($0, store: model) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Snowfall at favorite resorts", systemImage: "bell.badge").font(.headline)
                    Text("Measured snow only").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).disabled(alerts.requesting)
            if let notice = alerts.notice { Text(notice).font(.caption).foregroundStyle(.orange) }
            Divider()
            HStack {
                Text("Minimum (\(model.units.snowUnit))").frame(width: 94, alignment: .leading)
                Text("Notification title")
            }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            ForEach(amounts.indices, id: \.self) { i in
                HStack {
                    TextField("Min", text: $amounts[i]).frame(width: 94)
                        .accessibilityLabel("Level \(i+1) minimum in \(model.units.snowUnit)")
                    TextField("Message", text: $messages[i]).accessibilityLabel("Level \(i+1) title")
                }.textFieldStyle(.roundedBorder)
            }
            if !SnowTier.valid(draft) {
                Text("Enter increasing amounts above zero and a title for each level.").foregroundStyle(.orange).font(.callout)
            } else {
                Text("The highest minimum reached wins. Use {resort} to place the mountain name, or it’s added at the end.").foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Button("Restore defaults") { load(SnowTier.defaults) }
                Spacer()
                Button("Save levels") { alerts.save(draft); load(alerts.tiers) }
                    .buttonStyle(.borderedProminent).disabled(!SnowTier.valid(draft) || draft == alerts.tiers)
            }
            Divider()
            HStack {
                Picker("Sample", selection: $testLevel) {
                    ForEach(amounts.indices, id: \.self) { i in
                        Text(amounts[i] + " " + model.units.snowUnit).tag(i)
                    }
                }.frame(width: 160)
                Spacer()
                Button("Test notification", systemImage: "bell") {
                    guard draft.indices.contains(testLevel) else { return }
                    alerts.sendTest(draft[testLevel], resort: model.home?.name ?? "Your resort", units: model.units)
                }.help("Preview this level without saving changes or turning on automatic alerts.")
            }.disabled(alerts.requesting || !SnowTier.valid(draft))
            Divider()
            Label("Daily station reports", systemImage: "snowflake").font(.subheadline.bold())
            Text("While running, Snowbar checks every two hours. Each alert shows the station and its distance from the resort. Mountain totals may differ. Missing reports and reports over a day old stay silent.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(16).onAppear { load(alerts.tiers) }
    }
}
