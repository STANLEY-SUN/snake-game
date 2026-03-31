import SwiftUI

// MARK: - Models
struct Position: Equatable { var x: Int; var y: Int }
enum Direction { case up, down, left, right }
enum GameState { case menu, playing, paused, gameOver, settings }

struct Skin: Identifiable {
    let id: Int; let name: String; let emoji: String
    let headColor: Color; let bodyColor: Color; let glowColor: Color
}

struct LeaderboardEntry: Codable, Identifiable {
    var id: String = UUID().uuidString
    let score: Int; let level: Int; let skinId: Int; let date: String
}

struct Particle: Identifiable {
    let id = UUID()
    var x: CGFloat; var y: CGFloat
    var vx: CGFloat; var vy: CGFloat
    var life: Double; var maxLife: Double
    var color: Color; var size: CGFloat
}

struct TrailPoint: Identifiable {
    let id = UUID()
    var x: CGFloat; var y: CGFloat
    var life: Double; var color: Color
}

struct Achievement: Identifiable {
    let id: String; let name: String; let emoji: String; let description: String
    var isUnlocked: Bool = false
}

// MARK: - Color Extension
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0; Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: (a,r,g,b) = (255,(int>>8)*17,(int>>4 & 0xF)*17,(int & 0xF)*17)
        case 6: (a,r,g,b) = (255,int>>16,int>>8 & 0xFF,int & 0xFF)
        case 8: (a,r,g,b) = (int>>24,int>>16 & 0xFF,int>>8 & 0xFF,int & 0xFF)
        default:(a,r,g,b) = (255,0,0,0)
        }
        self.init(.sRGB, red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255, opacity: Double(a)/255)
    }

    // ✅ Fix: UIColor bridge to extract RGB — SwiftUI Color has no .red()/.green()/.blue()
    func toRGB() -> (r: Double, g: Double, b: Double) {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    static func interpolate(from: Color, to: Color, progress: Double) -> Color {
        let f = from.toRGB(); let t = to.toRGB()
        let p = max(0, min(1, progress))
        return Color(red: t.r + (f.r - t.r) * p,
                     green: t.g + (f.g - t.g) * p,
                     blue:  t.b + (f.b - t.b) * p)
    }
}

// MARK: - Game Logic
class SnakeGame: ObservableObject {
    let columns = 20; let rows = 22
    let initialSpeed: Double = 0.15

    let availableSkins: [Skin] = [
        Skin(id:0, name:"经典", emoji:"🟢", headColor:Color(hex:"00ff88"), bodyColor:Color(hex:"00cc66"), glowColor:Color(hex:"00ff88").opacity(0.4)),
        Skin(id:1, name:"火焰", emoji:"🔥", headColor:Color(hex:"ff6b35"), bodyColor:Color(hex:"ff4500"), glowColor:Color(hex:"ff4500").opacity(0.4)),
        Skin(id:2, name:"海洋", emoji:"🌊", headColor:Color(hex:"00d4ff"), bodyColor:Color(hex:"0099cc"), glowColor:Color(hex:"00d4ff").opacity(0.4)),
        Skin(id:3, name:"紫晶", emoji:"💜", headColor:Color(hex:"bf5fff"), bodyColor:Color(hex:"9933ff"), glowColor:Color(hex:"9933ff").opacity(0.4)),
        Skin(id:4, name:"樱花", emoji:"🌸", headColor:Color(hex:"ff69b4"), bodyColor:Color(hex:"ff1493"), glowColor:Color(hex:"ff1493").opacity(0.4))
    ]

    @Published var snake: [Position] = []
    @Published var food: Position = Position(x:5, y:5)
    @Published var score: Int = 0
    @Published var level: Int = 1
    @Published var highScore: Int = 0
    @Published var state: GameState = .menu
    @Published var selectedSkin: Int = 0
    @Published var foodsEaten: Int = 0
    @Published var leaderboard: [LeaderboardEntry] = []
    @Published var particles: [Particle] = []
    @Published var trails: [TrailPoint] = []
    @Published var showScorePopup: Bool = false
    @Published var scorePopupPosition: Position = Position(x:0, y:0)
    @Published var isShaking: Bool = false
    @Published var currentDirection: Direction = .right
    @Published var soundEnabled: Bool = true
    @Published var achievements: [Achievement] = []

    // ✅ Fix: nextDirection is the single variable changeDirection writes AND step() reads
    private var direction: Direction = .right
    private var nextDirection: Direction = .right
    private var timer: Timer?
    private var speed: Double = 0.15

    var currentSkin: Skin { availableSkins[selectedSkin] }

    init() { loadHighScore(); loadLeaderboard(); loadSoundSetting(); setupAchievements() }

    func start() {
        snake = [Position(x:10,y:11), Position(x:9,y:11), Position(x:8,y:11)]
        direction = .right; nextDirection = .right; currentDirection = .right
        score = 0; level = 1; foodsEaten = 0; speed = initialSpeed
        particles = []; trails = []; spawnFood(); state = .playing; scheduleTimer()
    }

    func pause()  { guard state == .playing else { return }; state = .paused; timer?.invalidate() }
    func resume() { guard state == .paused  else { return }; state = .playing; scheduleTimer() }
    func goToMenu()     { timer?.invalidate(); state = .menu }
    func goToSettings() { state = .settings }

    // ✅ Fix: writes to nextDirection (what step reads), not a separate pendingDirection
    func changeDirection(_ newDir: Direction) {
        switch (direction, newDir) {
        case (.up,.down),(.down,.up),(.left,.right),(.right,.left): break
        default: nextDirection = newDir
        }
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: speed, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.step() }
        }
    }

    private func step() {
        guard state == .playing else { return }
        direction = nextDirection
        currentDirection = direction

        guard let head = snake.first else { return }
        var newHead = head
        switch direction {
        case .up:    newHead.y -= 1
        case .down:  newHead.y += 1
        case .left:  newHead.x -= 1
        case .right: newHead.x += 1
        }

        if newHead.x < 0 || newHead.x >= columns || newHead.y < 0 || newHead.y >= rows || snake.contains(newHead) {
            spawnCollisionParticles(at: head); triggerShake(); endGame(); return
        }

        if let tail = snake.last {
            trails.append(TrailPoint(x: CGFloat(tail.x)+0.5, y: CGFloat(tail.y)+0.5, life: 0.5, color: currentSkin.bodyColor))
        }

        snake.insert(newHead, at: 0)

        if newHead == food {
            score += 10; foodsEaten += 1
            spawnFood(); spawnScoreParticles(at: newHead)
            scorePopupPosition = newHead; showScorePopup = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.showScorePopup = false }
            if foodsEaten % 5 == 0 { levelUp() }
            if score > highScore { highScore = score; saveHighScore() }
            checkAchievements()
        } else {
            snake.removeLast()
        }
    }

    private func levelUp() {
        level += 1; speed = max(0.06, speed - 0.012); scheduleTimer()
        spawnLevelUpEffect()
    }

    private func spawnFood() {
        var pos: Position
        repeat { pos = Position(x: Int.random(in: 0..<columns), y: Int.random(in: 0..<rows)) }
        while snake.contains(pos)
        food = pos
    }

    private func spawnScoreParticles(at pos: Position) {
        let colors = [Color(hex:"ffff00"), Color(hex:"ff00ff"), Color(hex:"00ffff"), Color(hex:"ff6600"), Color(hex:"00ff88")]
        for i in 0..<12 {
            let angle = Double.random(in: 0..<Double.pi*2)
            let spd = CGFloat.random(in: 3...7)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)*0.02) {
                self.particles.append(Particle(x: CGFloat(pos.x)+0.5, y: CGFloat(pos.y)+0.5,
                    vx: cos(angle)*spd, vy: sin(angle)*spd,
                    life: 1.0, maxLife: 1.0, color: colors.randomElement()!, size: CGFloat.random(in:4...8)))
            }
        }
    }

    private func spawnCollisionParticles(at pos: Position) {
        let hexes = ["ff0000","ff3300","ff6600","ff0044"]
        for i in 0..<20 {
            let angle = Double.random(in: 0..<Double.pi*2)
            let spd = CGFloat.random(in: 4...10)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)*0.015) {
                self.particles.append(Particle(x: CGFloat(pos.x)+0.5, y: CGFloat(pos.y)+0.5,
                    vx: cos(angle)*spd, vy: sin(angle)*spd,
                    life: 1.0, maxLife: 1.0, color: Color(hex: hexes.randomElement()!), size: CGFloat.random(in:6...12)))
            }
        }
    }

    private func spawnLevelUpEffect() {
        let colors = [Color(hex:"00ff88"), Color(hex:"00d4ff"), Color(hex:"ffd700")]
        for i in 0..<20 {
            let angle = Double(i) * (Double.pi*2 / 20)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)*0.03) {
                self.particles.append(Particle(x: CGFloat(self.columns)/2, y: CGFloat(self.rows)/2,
                    vx: cos(angle)*5, vy: sin(angle)*5,
                    life: 1.0, maxLife: 1.0, color: colors.randomElement()!, size: 8))
            }
        }
    }

    private func triggerShake() {
        isShaking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.isShaking = false }
    }

    func updateParticles() {
        for i in particles.indices {
            particles[i].x += particles[i].vx * 0.016
            particles[i].y += particles[i].vy * 0.016
            particles[i].vx *= 0.98; particles[i].vy *= 0.98
            particles[i].vy += 0.2
            particles[i].life -= 0.025
        }
        particles.removeAll { $0.life <= 0 }
        for i in trails.indices { trails[i].life -= 0.04 }
        trails.removeAll { $0.life <= 0 }
    }

    private func endGame() { timer?.invalidate(); state = .gameOver; saveToLeaderboard() }

    private func saveHighScore() { UserDefaults.standard.set(highScore, forKey: "snakeHighScore") }
    private func loadHighScore() { highScore = UserDefaults.standard.integer(forKey: "snakeHighScore") }
    private func saveSoundSetting() { UserDefaults.standard.set(soundEnabled, forKey: "snakeSoundEnabled") }
    private func loadSoundSetting() { soundEnabled = UserDefaults.standard.object(forKey: "snakeSoundEnabled") as? Bool ?? true }
    func toggleSound() { soundEnabled.toggle(); saveSoundSetting() }

    private func saveToLeaderboard() {
        let fmt = DateFormatter(); fmt.dateStyle = .medium
        let entry = LeaderboardEntry(score: score, level: level, skinId: selectedSkin, date: fmt.string(from: Date()))
        leaderboard.append(entry); leaderboard.sort { $0.score > $1.score }; leaderboard = Array(leaderboard.prefix(10))
        if let data = try? JSONEncoder().encode(leaderboard) { UserDefaults.standard.set(data, forKey: "snakeLeaderboard") }
    }

    private func loadLeaderboard() {
        if let data = UserDefaults.standard.data(forKey: "snakeLeaderboard"),
           let entries = try? JSONDecoder().decode([LeaderboardEntry].self, from: data) { leaderboard = entries }
    }

    func resetLeaderboard() { leaderboard = []; UserDefaults.standard.removeObject(forKey: "snakeLeaderboard") }

    private func setupAchievements() {
        achievements = [
            Achievement(id:"first",    name:"初次体验", emoji:"🎮", description:"完成第一局游戏"),
            Achievement(id:"score50",  name:"初露锋芒", emoji:"⭐", description:"单局得分超过50"),
            Achievement(id:"score100", name:"贪吃达人", emoji:"🌟", description:"单局得分超过100"),
            Achievement(id:"level3",   name:"步步高升", emoji:"📈", description:"达到3级"),
            Achievement(id:"level5",   name:"飞速成长", emoji:"🚀", description:"达到5级")
        ]
    }

    private func checkAchievements() {
        func unlock(_ id: String) {
            if let i = achievements.firstIndex(where: { $0.id == id }) { achievements[i].isUnlocked = true }
        }
        if score >= 50  { unlock("score50") }
        if score >= 100 { unlock("score100") }
        if level >= 3   { unlock("level3") }
        if level >= 5   { unlock("level5") }
        unlock("first")
    }
}

// MARK: - ContentView
struct ContentView: View {
    @StateObject private var game = SnakeGame()
    var body: some View {
        ZStack {
            Color(hex: "0a0a1a").ignoresSafeArea()
            switch game.state {
            case .menu:     MenuView(game: game)
            case .playing:  GameView(game: game)
            case .paused:   PauseView(game: game)
            case .gameOver: GameOverView(game: game)
            case .settings: SettingsView(game: game)
            }
        }
    }
}

// MARK: - MenuView
struct MenuView: View {
    @ObservedObject var game: SnakeGame
    @State private var floatUp = false
    @State private var showAchievements = false

    var body: some View {
        ZStack {
            BackgroundGridView()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    Text("🐍").font(.system(size: 80))
                        .scaleEffect(floatUp ? 1.1 : 1.0)
                        .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: floatUp)
                        .padding(.top, 50)

                    Text("贪吃蛇").font(.system(size: 44, weight: .black))
                        .foregroundStyle(LinearGradient(colors: [Color(hex:"00ff88"), Color(hex:"00d4ff")],
                                                        startPoint: .leading, endPoint: .trailing))
                        .shadow(color: Color(hex:"00ff88").opacity(0.4), radius: 10)

                    HStack(spacing: 4) {
                        Image(systemName: "trophy.fill").foregroundColor(.yellow)
                        Text("最高分: \(game.highScore)")
                    }.font(.title3).foregroundColor(.gray)

                    VStack(spacing: 14) {
                        Text("选择皮肤").font(.headline).foregroundColor(.white.opacity(0.8))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(game.availableSkins) { skin in
                                    EnhancedSkinButton(skin: skin, isSelected: game.selectedSkin == skin.id) {
                                        game.selectedSkin = skin.id
                                    }
                                }
                            }.padding(.horizontal, 8)
                        }
                    }
                    .padding(18).background(Color.white.opacity(0.05)).cornerRadius(20)
                    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.1), lineWidth: 1))

                    HStack(spacing: 20) {
                        IconButton(icon: game.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                                   color: game.soundEnabled ? Color(hex:"00ff88") : .gray) { game.toggleSound() }
                        IconButton(icon: "trophy.fill", color: Color(hex:"ffd700")) { showAchievements = true }
                    }

                    VStack(spacing: 14) {
                        GameButton(title: "开始游戏", gradient: [Color(hex:"00ff88"), Color(hex:"00cc66")]) { game.start() }
                        GameButton(title: "排行榜",   gradient: [Color(hex:"ffd700"), Color(hex:"ff8c00")]) { game.goToSettings() }
                    }
                    Spacer(minLength: 40)
                }.padding(.horizontal)
            }
        }
        .sheet(isPresented: $showAchievements) { AchievementsView(achievements: game.achievements) }
        .onAppear { floatUp = true }
    }
}

struct EnhancedSkinButton: View {
    let skin: Skin; let isSelected: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [skin.headColor, skin.bodyColor],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 56, height: 56)
                        .overlay(Circle().stroke(isSelected ? Color.white : Color.clear, lineWidth: 3))
                        .shadow(color: skin.glowColor, radius: isSelected ? 15 : 8)
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundColor(.white) }
                }
                Text(skin.name).font(.caption).foregroundColor(isSelected ? skin.headColor : .white.opacity(0.6))
            }
        }
        .scaleEffect(isSelected ? 1.15 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isSelected)
    }
}

struct IconButton: View {
    let icon: String; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 22)).foregroundColor(color)
                .frame(width: 50, height: 50).background(Color.white.opacity(0.1)).cornerRadius(12)
        }
    }
}

struct AchievementsView: View {
    let achievements: [Achievement]
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationView {
            ZStack {
                Color(hex: "0a0a1a").ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(achievements) { ach in
                            HStack(spacing: 16) {
                                Text(ach.emoji).font(.system(size: 36))
                                    .frame(width: 56, height: 56)
                                    .background(ach.isUnlocked ? Color.white.opacity(0.1) : Color.gray.opacity(0.15))
                                    .cornerRadius(12)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ach.name).font(.headline).foregroundColor(ach.isUnlocked ? .white : .gray)
                                    Text(ach.description).font(.caption).foregroundColor(.gray)
                                }
                                Spacer()
                                Image(systemName: ach.isUnlocked ? "checkmark.circle.fill" : "lock.fill")
                                    .foregroundColor(ach.isUnlocked ? Color(hex:"00ff88") : .gray)
                            }
                            .padding()
                            .background(ach.isUnlocked ? Color.white.opacity(0.05) : Color.gray.opacity(0.04))
                            .cornerRadius(12)
                        }
                    }.padding()
                }
            }
            .navigationTitle("成就").navigationBarTitleDisplayMode(.large)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) {
                Button("完成") { dismiss() }.foregroundColor(Color(hex:"00ff88"))
            }}
        }
    }
}

// MARK: - GameView
struct GameView: View {
    @ObservedObject var game: SnakeGame
    @State private var dragStart: CGPoint = .zero
    @State private var isDragging = false
    let cellSize: CGFloat = 16

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button { game.pause() } label: {
                    Image(systemName: "pause.circle.fill").font(.system(size: 36)).foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill").font(.caption).foregroundColor(Color(hex:"ffd700"))
                        Text("\(game.score)").font(.system(size: 26, weight: .bold)).foregroundColor(Color(hex:"00ff88"))
                    }
                    HStack(spacing: 4) {
                        Text("Lv.\(game.level)").font(.caption).foregroundColor(.white.opacity(0.7))
                        Text("•").foregroundColor(.gray)
                        Text("\(game.foodsEaten)个").font(.caption).foregroundColor(.gray)
                    }
                }
            }.padding(.horizontal, 16)

            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(hex:"0f0f23"))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(game.currentSkin.glowColor, lineWidth: 2))
                    .shadow(color: game.currentSkin.glowColor.opacity(0.3), radius: 8)

                Canvas { ctx, _ in
                    let gc = Color(hex:"1a1a3a").opacity(0.5)
                    for x in 0..<game.columns {
                        for y in 0..<game.rows {
                            let rect = CGRect(x: CGFloat(x)*cellSize+1, y: CGFloat(y)*cellSize+1, width: cellSize-2, height: cellSize-2)
                            ctx.stroke(Path(rect), with: .color(gc), lineWidth: 0.5)
                        }
                    }
                }

                ForEach(game.trails) { trail in
                    Circle().fill(trail.color).frame(width: 7, height: 7)
                        .position(x: trail.x * cellSize, y: trail.y * cellSize)
                        .opacity(trail.life * 0.5)
                }

                ForEach(0..<game.snake.count, id: \.self) { i in
                    let pos = game.snake[i]; let isHead = i == 0
                    let progress = game.snake.count > 1 ? Double(i) / Double(game.snake.count - 1) : 0
                    SnakeCellView(pos: pos, cellSize: cellSize,
                                  headColor: game.currentSkin.headColor,
                                  bodyColor: game.currentSkin.bodyColor,
                                  gradientProgress: progress, isHead: isHead,
                                  direction: game.currentDirection)
                }

                FoodView(pos: game.food, cellSize: cellSize)

                ForEach(game.particles) { p in
                    Circle().fill(p.color).frame(width: p.size, height: p.size)
                        .position(x: p.x * cellSize, y: p.y * cellSize)
                        .opacity(max(0, p.life / p.maxLife))
                        .scaleEffect(max(0.1, p.life / p.maxLife))
                }

                if game.showScorePopup {
                    Text("+10").font(.system(size: 22, weight: .bold))
                        .foregroundColor(Color(hex:"ffff00")).shadow(color: .black, radius: 3)
                        .position(x: CGFloat(game.scorePopupPosition.x) * cellSize + cellSize,
                                  y: CGFloat(game.scorePopupPosition.y) * cellSize - 8)
                        .transition(.asymmetric(insertion: .scale(scale: 0.5).combined(with: .opacity), removal: .opacity))
                }
            }
            .frame(width: cellSize * CGFloat(game.columns), height: cellSize * CGFloat(game.rows))
            .offset(x: game.isShaking ? 7 : 0)
            .animation(game.isShaking ? .easeInOut(duration: 0.06).repeatCount(5, autoreverses: true) : .default, value: game.isShaking)
            .gesture(
                DragGesture(minimumDistance: 15)
                    .onChanged { value in
                        if !isDragging { dragStart = value.startLocation; isDragging = true }
                        let dx = value.location.x - dragStart.x
                        let dy = value.location.y - dragStart.y
                        if abs(dx) > abs(dy) && abs(dx) > 25 {
                            game.changeDirection(dx > 0 ? .right : .left); isDragging = false
                        } else if abs(dy) > abs(dx) && abs(dy) > 25 {
                            game.changeDirection(dy > 0 ? .down : .up); isDragging = false
                        }
                    }
                    .onEnded { _ in isDragging = false }
            )

            HStack {
                Image(systemName: "hand.draw.fill").font(.caption).foregroundColor(.white.opacity(0.35))
                Text("滑动控制方向").font(.caption).foregroundColor(.white.opacity(0.35))
            }.padding(.top, 4)
        }
        .padding()
        .onReceive(Timer.publish(every: 0.016, on: .main, in: .common).autoconnect()) { _ in
            game.updateParticles()
        }
    }
}

// MARK: - SnakeCellView
struct SnakeCellView: View {
    let pos: Position; let cellSize: CGFloat
    let headColor: Color; let bodyColor: Color
    let gradientProgress: Double; let isHead: Bool; let direction: Direction

    var currentColor: Color {
        isHead ? headColor : Color.interpolate(from: headColor, to: bodyColor, progress: gradientProgress)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: isHead ? 5 : 4)
                .fill(currentColor).frame(width: cellSize-2, height: cellSize-2)
                .shadow(color: currentColor.opacity(0.4), radius: isHead ? 4 : 1)
            if isHead {
                HStack(spacing: 2) {
                    Circle().fill(Color.white).frame(width: 3, height: 3)
                    Circle().fill(Color.white).frame(width: 3, height: 3)
                }
                .rotationEffect(eyeAngle(for: direction))
                .offset(y: -2)
            }
        }
        .position(x: CGFloat(pos.x)*cellSize + cellSize/2, y: CGFloat(pos.y)*cellSize + cellSize/2)
    }

    private func eyeAngle(for dir: Direction) -> Angle {
        switch dir { case .up: return .degrees(-90); case .down: return .degrees(90);
                     case .left: return .degrees(180); case .right: return .degrees(0) }
    }
}

// MARK: - FoodView
struct FoodView: View {
    let pos: Position; let cellSize: CGFloat
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(Color(hex:"ff3366"))
                .shadow(color: Color(hex:"ff3366").opacity(0.8), radius: pulse ? 12 : 5)
                .frame(width: cellSize-4, height: cellSize-4)
            Circle().fill(Color.white.opacity(0.5)).frame(width: 5, height: 5).offset(x: -2, y: -2)
        }
        .position(x: CGFloat(pos.x)*cellSize + cellSize/2, y: CGFloat(pos.y)*cellSize + cellSize/2)
        .scaleEffect(pulse ? 1.2 : 1.0)
        .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

// MARK: - BackgroundGridView
struct BackgroundGridView: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 30; let color = Color(hex:"00ff88").opacity(0.04)
            for x in stride(from: CGFloat(0), to: size.width, by: step) {
                var p = Path(); p.move(to: CGPoint(x:x,y:0)); p.addLine(to: CGPoint(x:x,y:size.height))
                ctx.stroke(p, with: .color(color), lineWidth: 1)
            }
            for y in stride(from: CGFloat(0), to: size.height, by: step) {
                var p = Path(); p.move(to: CGPoint(x:0,y:y)); p.addLine(to: CGPoint(x:size.width,y:y))
                ctx.stroke(p, with: .color(color), lineWidth: 1)
            }
        }.ignoresSafeArea()
    }
}

// MARK: - GameButton
struct GameButton: View {
    let title: String; let gradient: [Color]; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 220, height: 54)
                .background(LinearGradient(colors: gradient, startPoint: .leading, endPoint: .trailing))
                .cornerRadius(27).shadow(color: gradient[0].opacity(0.4), radius: 12, y: 5)
        }
    }
}

// MARK: - PauseView
struct PauseView: View {
    @ObservedObject var game: SnakeGame
    var body: some View {
        ZStack {
            Color.black.opacity(0.85).ignoresSafeArea()
            VStack(spacing: 32) {
                Text("⏸").font(.system(size: 70)).shadow(color: Color(hex:"00ff88"), radius: 10)
                Text("游戏暂停").font(.system(size: 38, weight: .bold)).foregroundColor(.white)
                VStack(spacing: 16) {
                    GameButton(title: "继续",    gradient: [Color(hex:"00ff88"), Color(hex:"00cc66")]) { game.resume() }
                    GameButton(title: "返回菜单", gradient: [Color(hex:"666666"), Color(hex:"444444")]) { game.goToMenu() }
                }
            }
        }
    }
}

// MARK: - GameOverView
struct GameOverView: View {
    @ObservedObject var game: SnakeGame
    @State private var show = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.95).ignoresSafeArea()
            VStack(spacing: 26) {
                Text("💀").font(.system(size: 70))
                    .scaleEffect(show ? 1 : 0.3).opacity(show ? 1 : 0)
                    .animation(.spring(response: 0.5), value: show)
                Text("游戏结束").font(.system(size: 40, weight: .bold)).foregroundColor(Color(hex:"ff3366"))
                    .opacity(show ? 1 : 0).animation(.easeOut.delay(0.2), value: show)
                VStack(spacing: 12) {
                    Text("\(game.score)").font(.system(size: 56, weight: .black)).foregroundColor(Color(hex:"00ff88"))
                    Text("分").font(.caption).foregroundColor(.gray)
                    HStack(spacing: 36) {
                        StatBox(title: "等级", value: "\(game.level)",    color: Color(hex:"00d4ff"))
                        StatBox(title: "最高", value: "\(game.highScore)", color: Color(hex:"ffd700"))
                    }
                }
                .opacity(show ? 1 : 0).animation(.easeOut.delay(0.3), value: show)
                VStack(spacing: 14) {
                    GameButton(title: "再来一局", gradient: [Color(hex:"ff3366"), Color(hex:"ff6699")]) { game.start() }
                    GameButton(title: "返回菜单", gradient: [Color(hex:"555555"), Color(hex:"333333")]) { game.goToMenu() }
                }
                .opacity(show ? 1 : 0).animation(.easeOut.delay(0.5), value: show)
            }.padding()
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { show = true } }
    }
}

struct StatBox: View {
    let title: String; let value: String; let color: Color
    var body: some View {
        VStack(spacing: 6) {
            Text(value).font(.system(size: 28, weight: .bold)).foregroundColor(color)
            Text(title).font(.caption2).foregroundColor(.gray)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(Color.white.opacity(0.05)).cornerRadius(12)
    }
}

// MARK: - SettingsView
struct SettingsView: View {
    @ObservedObject var game: SnakeGame
    @State private var selectedTab = 0
    var body: some View {
        ZStack {
            BackgroundGridView()
            VStack(spacing: 0) {
                HStack {
                    Button { game.goToMenu() } label: {
                        Image(systemName: "chevron.left").font(.title2).foregroundColor(.white)
                    }
                    Spacer()
                    Text("排行榜").font(.title2.bold()).foregroundColor(.white)
                    Spacer()
                    Button { game.resetLeaderboard() } label: {
                        Text("清空").font(.caption).foregroundColor(.red)
                    }
                }.padding()
                Picker("", selection: $selectedTab) {
                    Text("排行榜").tag(0); Text("设置").tag(1)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.bottom, 16)

                if selectedTab == 0 {
                    if game.leaderboard.isEmpty {
                        Spacer()
                        VStack(spacing: 14) {
                            Text("🏆").font(.system(size: 70))
                            Text("暂无记录").foregroundColor(.gray)
                            Text("开始游戏来创建记录吧！").font(.caption).foregroundColor(.gray.opacity(0.6))
                        }
                        Spacer()
                    } else {
                        ScrollView {
                            VStack(spacing: 12) {
                                ForEach(Array(game.leaderboard.enumerated()), id: \.element.id) { i, entry in
                                    LeaderboardRow(rank: i+1, entry: entry,
                                        skin: game.availableSkins.first { $0.id == entry.skinId } ?? game.availableSkins[0])
                                }
                            }.padding()
                        }
                    }
                } else {
                    VStack(spacing: 20) {
                        SettingsRow(icon: "speaker.wave.2.fill", title: "音效", isOn: game.soundEnabled) { game.toggleSound() }
                        SettingsRow(icon: "trash.fill", title: "清空排行榜", isOn: false, isDestructive: true) { game.resetLeaderboard() }
                    }.padding()
                }
                Spacer()
            }.padding(.top, 50)
        }
    }
}

struct SettingsRow: View {
    let icon: String; let title: String; let isOn: Bool
    var isDestructive: Bool = false; let action: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.title2)
                .foregroundColor(isDestructive ? .red : Color(hex:"00ff88")).frame(width: 40)
            Text(title).foregroundColor(isDestructive ? .red : .white)
            Spacer()
            if !isDestructive {
                Toggle("", isOn: .constant(isOn)).labelsHidden().tint(Color(hex:"00ff88"))
                    .onTapGesture { action() }
            } else {
                Button(action: action) {
                    Text("确认").font(.caption).foregroundColor(.red)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.red.opacity(0.2)).cornerRadius(8)
                }
            }
        }
        .padding().background(Color.white.opacity(0.05)).cornerRadius(12)
    }
}

struct LeaderboardRow: View {
    let rank: Int; let entry: LeaderboardEntry; let skin: Skin
    var rankColor: Color {
        switch rank { case 1: return Color(hex:"ffd700"); case 2: return Color(hex:"c0c0c0");
                      case 3: return Color(hex:"cd7f32"); default: return Color(hex:"666666") }
    }
    var body: some View {
        HStack(spacing: 16) {
            Text("#\(rank)").font(.headline).foregroundColor(rankColor).frame(width: 40)
            Circle().fill(skin.headColor).frame(width: 34, height: 34).shadow(color: skin.headColor.opacity(0.4), radius: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(entry.score) 分").font(.headline).foregroundColor(.white)
                HStack {
                    Text("Lv.\(entry.level)").font(.caption).foregroundColor(skin.headColor)
                    Text("•").foregroundColor(.gray)
                    Text(entry.date).font(.caption).foregroundColor(.gray)
                }
            }
            Spacer()
            if rank == 1 { Image(systemName: "crown.fill").foregroundColor(Color(hex:"ffd700")) }
        }
        .padding().background(Color.white.opacity(0.05)).cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(rank <= 3 ? rankColor.opacity(0.3) : Color.clear, lineWidth: 1))
    }
}

#Preview { ContentView() }