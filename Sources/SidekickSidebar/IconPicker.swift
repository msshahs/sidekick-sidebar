import SwiftUI

/// Arc's Space icon picker: 298x298, "Emoji | Icon" switch, 8-column grid of
/// 30pt cells, emoji search + category bar, 56 glyphs. Picking commits immediately, like Arc.
struct IconPicker: View {
  let current: String?
  /// Shows Arc's 🗑 "remove icon" button (Change Space Icon…, not the new-space flow).
  let canRemove: Bool
  let pick: (String?) -> Void
  @State private var emojiTab = true
  @State private var query = ""
  @State private var category = 0
  @FocusState private var searchFocused: Bool

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 8) {
        HStack(spacing: 0) {
          segment("Emoji", on: emojiTab) { emojiTab = true }
          segment("Icon", on: !emojiTab) { emojiTab = false }
        }
        .frame(width: 106, height: 24).clipShape(RoundedRectangle(cornerRadius: 6))
        if canRemove {
          Image(systemName: "trash").font(.system(size: 12)).frame(width: 24, height: 24)
            .contentShape(Rectangle()).onTapGesture { pick(nil) }.help("Remove icon")
        }
      }
      if emojiTab {
        TextField("Search", text: $query).textFieldStyle(.roundedBorder).frame(width: 252).focused($searchFocused)
        grid(emojis.map { ($0, $0) })
        HStack(spacing: 0) {
          ForEach(Self.emojiSets.indices, id: \.self) { i in
            Image(systemName: Self.emojiSets[i].symbol).font(.system(size: 13))
              .foregroundStyle(category == i && query.isEmpty ? .white : .gray)
              .frame(width: 31, height: 30).contentShape(Rectangle())
              .onTapGesture { category = i; query = "" }
          }
        }
      } else {
        grid(Self.glyphs.map { ($0, $0) })
      }
    }
    .padding(.top, 15).padding(.bottom, 8)
    .frame(width: 298, height: 298)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
    .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { searchFocused = true } } // popover must be on screen first
  }

  private var emojis: [String] {
    let q = query.lowercased().trimmingCharacters(in: .whitespaces)
    if q.isEmpty { return Self.emojiSets[category].list.map(\.0) }
    return Self.emojiSets.flatMap(\.list).filter { $0.1.contains(q) }.map(\.0)
  }

  private func segment(_ title: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(on ? .white : Color(white: 0.8))
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(on ? Color(hex: 0x2F6FD6) : Color(hex: 0x474753)) // white text passes AA on both
      .contentShape(Rectangle()).onTapGesture(perform: tap)
  }

  private func grid(_ items: [(id: String, value: String)]) -> some View {
    ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 1), count: 8), spacing: 3) {
        ForEach(items, id: \.id) { item in
          SpaceIcon(name: item.value).font(.system(size: emojiTab ? 22 : 15))
            .frame(width: 30, height: 30)
            .background(item.value == current ? Color(hex: 0x6A7183) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle()).onTapGesture { pick(item.value) }
        }
      }
    }
    .frame(width: 264)
  }

  /// Arc's 56 icons (Ionicons), as the closest SF Symbols.
  static let glyphs = ["star.fill", "bookmark.fill", "heart.fill", "flag.fill", "bolt.fill", "triangle", "cross.case.fill", "bell.fill",
    "lightbulb.fill", "square.on.circle.fill", "grid", "square.grid.3x3.fill", "square.3.layers.3d", "server.rack", "rectangle.stack.fill", "doc.on.doc.fill",
    "folder.fill", "tray.full.fill", "calendar", "envelope.fill", "checkmark.square.fill", "doc.fill", "book", "ellipsis.bubble.fill",
    "person.2.fill", "terminal.fill", "hammer.fill", "square.fill", "oval.portrait.fill", "circle.fill", "moon.fill", "sun.max.fill",
    "planet", "leaf.fill", "cloud.fill", "pawprint.fill", "bag.fill", "gift.fill", "bed.double.fill", "fork.knife",
    "dumbbell.fill", "airplane", "music.note", "paintpalette.fill", "video.fill", "bandage.fill", "chevron.left.forwardslash.chevron.right", "baseball.fill",
    "cloud", "map.fill", "flame.fill", "takeoutbag.and.cup.and.straw.fill", "theatermasks.fill", "doc.plaintext.fill", "hand.thumbsup.fill", "tram.fill"]

  /// Arc's 8 emoji categories (smileys, nature, food, activity, travel, objects, symbols, flags), with search words.
  static let emojiSets: [(symbol: String, list: [(String, String)])] = [
    ("face.smiling", [("😀", "grin smile happy"), ("😄", "smile happy"), ("😊", "blush smile"), ("😎", "cool sunglasses"), ("🤓", "nerd"), ("🥳", "party"),
      ("😍", "love heart eyes"), ("🤔", "think"), ("😴", "sleep"), ("🤯", "mind blown"), ("😇", "angel"), ("🙂", "slight smile"), ("😂", "laugh joy"),
      ("🥰", "love"), ("😌", "relieved calm"), ("🤗", "hug"), ("👋", "wave hello"), ("👍", "thumbs up"), ("🙌", "hands celebrate"), ("💪", "strong muscle"),
      ("🧠", "brain"), ("👀", "eyes look"), ("🧑‍💻", "coder developer work"), ("👩‍🏫", "teacher school")]),
    ("sun.max", [("🌴", "palm beach vacation"), ("🌲", "tree forest"), ("🌸", "flower blossom"), ("🌻", "sunflower"), ("🌙", "moon night"), ("☀️", "sun"),
      ("⭐️", "star"), ("🌈", "rainbow"), ("🔥", "fire"), ("🌊", "wave ocean sea"), ("🍀", "clover luck"), ("🌵", "cactus"), ("🐶", "dog"), ("🐱", "cat"),
      ("🦊", "fox"), ("🐼", "panda"), ("🐝", "bee"), ("🦋", "butterfly"), ("🐢", "turtle"), ("🌍", "earth world")]),
    ("cup.and.saucer", [("☕️", "coffee"), ("🍕", "pizza"), ("🍔", "burger"), ("🍜", "noodles ramen"), ("🍣", "sushi"), ("🥗", "salad"), ("🍎", "apple"),
      ("🍩", "donut"), ("🍪", "cookie"), ("🍰", "cake"), ("🍷", "wine"), ("🍺", "beer"), ("🧋", "boba tea"), ("🥑", "avocado"), ("🌮", "taco"), ("🍳", "cooking egg")]),
    ("medal", [("⚽️", "soccer football"), ("🏀", "basketball"), ("🎾", "tennis"), ("🏋️", "gym weights"), ("🧘", "yoga"), ("🚴", "bike cycling"), ("🏃", "run"),
      ("🎮", "game controller"), ("🎨", "art paint"), ("🎵", "music"), ("🎬", "movie film"), ("📸", "camera photo"), ("🎯", "target goal"), ("🏆", "trophy win"),
      ("🎲", "dice"), ("🎸", "guitar")]),
    ("car", [("✈️", "plane travel flight"), ("🚗", "car"), ("🚆", "train"), ("🚀", "rocket launch"), ("🏠", "home house"), ("🏢", "office building work"),
      ("🏫", "school university"), ("🏖️", "beach"), ("🏔️", "mountain"), ("🗽", "new york"), ("🗺️", "map"), ("⛺️", "camping tent"), ("🚲", "bicycle"),
      ("🌆", "city"), ("🏝️", "island"), ("🧳", "luggage trip")]),
    ("gift", [("💻", "laptop computer work"), ("📱", "phone"), ("📚", "books study read"), ("📝", "notes write"), ("💼", "briefcase work job"), ("📅", "calendar"),
      ("📈", "chart growth"), ("💰", "money"), ("🛒", "shopping cart"), ("🎁", "gift"), ("🔑", "key"), ("🔧", "wrench tool"), ("💡", "idea bulb"),
      ("📦", "package box"), ("🧾", "receipt"), ("🎓", "graduation school")]),
    ("heart", [("❤️", "heart love red"), ("🧡", "orange heart"), ("💛", "yellow heart"), ("💚", "green heart"), ("💙", "blue heart"), ("💜", "purple heart"),
      ("✅", "check done"), ("❌", "cross no"), ("⚠️", "warning"), ("⭕️", "circle"), ("💯", "hundred"), ("♻️", "recycle"), ("✨", "sparkles"),
      ("🔴", "red circle"), ("🟢", "green circle"), ("🔵", "blue circle")]),
    ("flag", [("🏁", "checkered flag"), ("🚩", "red flag"), ("🏳️", "white flag"), ("🏴", "black flag"), ("🇺🇸", "usa united states"), ("🇮🇳", "india"),
      ("🇬🇧", "uk britain"), ("🇨🇦", "canada"), ("🇯🇵", "japan"), ("🇩🇪", "germany"), ("🇫🇷", "france"), ("🇲🇽", "mexico")]),
  ]
}
