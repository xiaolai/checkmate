import SwiftUI
import CheckmateCore

/// Native sheet for switching between isolated local learner profiles and creating new profiles with one click.
/// Kid profiles are listed and offered only while `TrainingRolloutPolicy.kidProfileEnabled`; a hidden profile stays saved.
struct ProfileSwitcherSheet:View {
    @ObservedObject var model:NativeModel
    @Environment(\.dismiss) private var dismiss
    @State private var creating=false
    @State private var newName=""
    @State private var newMode:LearnerMode = .standard
    @State private var newAvatar:LearnerAvatar = .star

    var body:some View {
        VStack(alignment:.leading,spacing:Metrics.padding) {
            HStack {
                Text("Learner Profiles")
                    .sectionHeading(.title2.bold())
                Spacer()
                Button("Done") {dismiss()}
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("profile-sheet-done")
            }

            if creating {
                createProfileForm
            } else {
                ScrollView {
                    profileList
                }
                .softVerticalScrollEdge()
                HStack {
                    Button {
                        newName=""
                        newMode = .standard
                        newAvatar = .star
                        creating=true
                    } label: {
                        Label(String(localized:"Add Profile",bundle:.checkmate),symbol:.addProfile)
                    }
                    .accessibilityIdentifier("profile-add-button")
                    Spacer()
                }
            }
        }
        .padding(Metrics.sheetPadding)
        .frame(
            minWidth:Metrics.profileSheetMinWidth,
            idealWidth:Metrics.profileSheetIdealWidth,
            minHeight:Metrics.profileSheetMinHeight,
            idealHeight:Metrics.profileSheetIdealHeight
        )
    }

    /// The modes this build offers a new profile.
    static var offeredModes:[LearnerMode] {LearnerMode.allCases.filter(TrainingRolloutPolicy.offersMode)}
    /// The profiles listed: those in an offered mode, and always the active one.
    static func listed(_ profiles:[LearnerProfile],active:String)->[LearnerProfile] {
        profiles.filter{$0.id == active || TrainingRolloutPolicy.offersMode($0.mode)}
    }

    private var profileList:some View {
        VStack(spacing:Metrics.controlHorizontalPadding) {
            ForEach(Self.listed(model.profiles,active:model.activeProfile.id)) {profile in
                let isActive=profile.id == model.activeProfile.id
                HStack(spacing:Metrics.panelPadding) {
                    AppSymbol.avatar(profile.avatar).image
                        .font(.largeTitle)
                        .foregroundStyle(profile.mode == .kid ? Color.orange:Color.accentColor)
                        .frame(width:Metrics.arcadePieceSize,height:Metrics.arcadePieceSize)
                        .accessibilityHidden(true)

                    VStack(alignment:.leading,spacing:Metrics.microGap) {
                        HStack(spacing:Metrics.compactGap) {
                            Text(profile.name).font(.headline)
                            if isActive {
                                Text("Active")
                                    .font(.caption.bold())
                                    .padding(.horizontal,Metrics.compactGap)
                                    .padding(.vertical,Metrics.microGap)
                                    .background(Color.accentColor.opacity(0.18),in:Capsule())
                            }
                        }
                        Text(profile.mode.title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text(profile.currentStage.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !isActive {
                        Button("Switch") {
                            model.switchProfile(id:profile.id)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("profile-switch-\(profile.id)")
                    }
                }
                .padding(Metrics.cardPadding)
                .background(
                    RoundedRectangle(cornerRadius:Metrics.cardRadius)
                        .fill(isActive ? Color.accentColor.opacity(0.10):Color(nsColor:.controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius:Metrics.cardRadius)
                        .strokeBorder(isActive ? Color.accentColor:Color.secondary.opacity(0.2),lineWidth:isActive ? 1.5:1)
                )
            }
        }
    }

    private var createProfileForm:some View {
        VStack(alignment:.leading,spacing:Metrics.cardPadding) {
            Text("New Learner Profile").sectionHeading()
            TextField("Name",text:$newName)
                .textFieldStyle(.roundedBorder)
                .onSubmit {createAndSwitchProfile()}
                .accessibilityIdentifier("profile-name-field")

            if Self.offeredModes.count > 1 {
                Picker("Mode",selection:$newMode) {
                    ForEach(Self.offeredModes,id:\.self) {mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
            Text(newMode.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing:Metrics.controlHorizontalPadding) {
                ForEach(LearnerAvatar.allCases,id:\.self) {avatar in
                    let isSelected=newAvatar == avatar
                    Button {
                        newAvatar=avatar
                    } label: {
                        AppSymbol.avatar(avatar).image
                            .font(.title2)
                            .foregroundStyle(isSelected ? Color.accentColor:.primary)
                            .padding(Metrics.compactGap)
                            .background(isSelected ? Color.accentColor.opacity(0.22):Color.clear,in:Circle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(avatar.title)
                    .accessibilityAddTraits(isSelected ? .isSelected:[])
                }
            }

            HStack {
                Button("Cancel") {creating=false}
                Spacer()
                Button("Create & Switch") {
                    createAndSwitchProfile()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("profile-create-confirm")
            }
        }
    }

    private func createAndSwitchProfile() {
        let clean=newName.trimmingCharacters(in:.whitespacesAndNewlines)
        let finalName=clean.isEmpty ? (newMode == .kid ? String(localized:"Little Star",bundle:.checkmate):String(localized:"Player",bundle:.checkmate)):clean
        model.createProfile(name:finalName,avatar:newAvatar,mode:newMode)
        creating=false
        dismiss()
    }
}
