import SwiftUI

/// Licence credits for bundled music. The Creative Commons Attribution licence requires this to be easy to find.
struct ProfileCreditsView: View {
    private let macLeodTracks = [
        "Deep Relaxation",
        "Ethereal Relaxation",
        "Peace of Mind",
        "Relaxing Piano Music",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Music by Kevin MacLeod")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text("Used in Sounds > Music. Shortened and looped for continuous playback.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                    ForEach(macLeodTracks, id: \.self) { title in
                        Text("\(title) Kevin MacLeod (incompetech.com)\nLicensed under Creative Commons: By Attribution 4.0")
                            .font(.footnote)
                            .foregroundStyle(Palette.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Link("creativecommons.org/licenses/by/4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.accent)
                    Link("incompetech.com", destination: URL(string: "https://incompetech.com")!)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Nature recordings")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text("Gentle Rain (Light Rain Distant Thunder) and Ocean Waves (Ocean Waves on a Tropical Beach) are CC0 recordings. Babbling Stream (Shallow small river with stony riverbed) is public domain. All three are from Wikimedia Commons.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Forest Ambience Gravity Sound\nLicensed under Creative Commons: By Attribution 4.0\nSource: commons.wikimedia.org")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Shortened and looped for continuous playback.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Meditation recordings")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text("Singing Bowl: \"The sound of a singing bowl\" by Valera N. Trubin\nLicensed under Creative Commons: By Attribution 4.0")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Himalayan Atmosphere Kevin MacLeod (incompetech.com)\nLicensed under Creative Commons: By Attribution 3.0\nhttps://creativecommons.org/licenses/by/3.0/")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Bowl Strikes uses public-domain bowl recordings by BambooBeast. Gong Bath uses a CC0 gong recording. All are from Wikimedia Commons. Shortened, looped and rearranged for continuous playback.")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Original Drowse music")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text("Calm Pads, Soft Piano, Music Box, Deep Space, Singing Bowls (Music), Sleep Pad and Delta Drift were composed for Drowse. The piano, pad and music box parts use the FluidR3 GM SoundFont (MIT licence).")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Narration")
                        .font(.headline)
                        .foregroundStyle(Palette.text)
                    Text("Stories and meditations are narrated by synthetic voices generated with the Kokoro text-to-speech model (Apache-2.0).")
                        .font(.footnote)
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
            .padding(Metrics.margin)
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
        .nightScreen()
    }
}
