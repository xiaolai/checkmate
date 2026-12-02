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
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Learner Profiles")
                    .font(.title2.bold())
                Spacer()
                Button("Done") {dismiss()}
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("profile-sheet-done")
            }

            if creating {
                createProfileForm
            } else {
                profileList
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
        .padding(20)
        .frame(width:440)
    }

    /// The modes this build offers a new profile.
    static var offeredModes:[LearnerMode] {LearnerMode.allCases.filter(TrainingRolloutPolicy.offersMode)}
    /// The profiles listed: those in an offered mode, and always the active one.
    static func listed(_ profiles:[LearnerProfile],active:String)->[LearnerProfile] {
        profiles.filter{$0.id == active || TrainingRolloutPolicy.offersMode($0.mode)}
    }

    private var profileList:some View {
        VStack(spacing:10) {
            ForEach(Self.listed(model.profiles,active:model.activeProfile.id)) {profile in
                let isActive=profile.id == model.activeProfile.id
                HStack(spacing:14) {
                    Image(systemName:profile.avatar.symbolName)
                        .font(.largeTitle)
                        .foregroundStyle(profile.mode == .kid ? Color.orange : Color.accentColor)
                        .frame(width:36,height:36)
                        .accessibilityHidden(true)

                    VStack(alignment:.leading,spacing:2) {
                        HStack(spacing:6) {
                            Text(profile.name).font(.headline)
                            if isActive {
                                Text("Active")
                                    .font(.caption.bold())
                                    .padding(.horizontal,6)
                                    .padding(.vertical,2)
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
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius:10)
                        .fill(isActive ? Color.accentColor.opacity(0.10) : Color(nsColor:.controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius:10)
                        .strokeBorder(isActive ? Color.accentColor : Color.secondary.opacity(0.2),lineWidth:isActive ? 1.5 : 1)
                )
            }
        }
    }

    private var createProfileForm:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("New Learner Profile").font(.headline)
            TextField("Name",text:$newName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("profile-name-field")

            Picker("Mode",selection:$newMode) {
                ForEach(Self.offeredModes,id:\.self) {mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(newMode.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing:10) {
                ForEach(LearnerAvatar.allCases,id:\.self) {avatar in
                    Button {
                        newAvatar=avatar
                    } label: {
                        Image(systemName:avatar.symbolName)
                            .font(.title2)
                            .padding(6)
                            .background(newAvatar == avatar ? Color.accentColor.opacity(0.22) : Color.clear,in:Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(avatar.title)
                }
            }

            HStack {
                Button("Cancel") {creating=false}
                Spacer()
                Button("Create & Switch") {
                    let clean=newName.trimmingCharacters(in:.whitespacesAndNewlines)
                    let finalName=clean.isEmpty ? (newMode == .kid ? String(localized:"Little Star",bundle:.checkmate) : String(localized:"Player",bundle:.checkmate)) : clean
                    model.createProfile(name:finalName,avatar:newAvatar,mode:newMode)
                    creating=false
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("profile-create-confirm")
            }
        }
    }
}
