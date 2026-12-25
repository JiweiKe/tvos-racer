// 改动记录：2026-12-24 新建 tvOS 赛车游戏：伪3D公路、手柄陀螺仪转向、RT油门、LT刹车、A键开始/重开
// 改动记录：2026-12-24 陀螺全零再修：改 valueChangedHandler 回调存值（轮询读不到，水果忍者同法）、诊断显示 ua/rr/acc 全量、转向用 ua.x+rr.y 积分（Switch模式无gravity分解）
// 改动记录：2026-12-24 路面像后退修复：worldZ 距离项取反（条纹向车后流）；路面再细化 96段、条纹频率4.4->10
// 改动记录：2026-12-24 陀螺数字不变再修：诊断移到开赛前也更新（原 guard running 挡住）、只认 extendedGamepad 手柄（防误读遥控器零值）、诊断显示 gx/gy/gz 全轴
// 改动记录：2026-12-24 陀螺仪没反应修复：须 sensorsActive=true 才有数据（水果忍者实测），gravity.x 符号取反，HUD 加陀螺诊断值
// 改动记录：2026-12-24 修复粗糙感：声效接入、路面60段细化+噪点纹理、背景视差滚动、路边物加密、车流相对速度提升、车身振动
// 改动记录：2026-12-24 背景改用生成风景图（晚霞雪山海滨城市，带视差偏移）
// 改动记录：2026-12-24 车辆改用生成图片精灵（红/蓝/黄/绿四色尾部图，抠图透明底）
// 改动记录：2026-12-24 画质增强（分层远景/云/路灯树木/草地条纹/车身渐变高光/暗角）+ 氮气加速（X/RB，超车积攒、喷火速度线）
import SwiftUI
import GameController

struct TrafficCar: Identifiable {
    let id = UUID()
    var lane: Double        // -1...1
    var z: Double           // 1 far ... 0 near
    var speed: Double
    var sprite: String
}

final class GameState: ObservableObject {
    @Published var running = false
    @Published var crashed = false
    @Published var score = 0
    @Published var best = UserDefaults.standard.integer(forKey: "racerBest")
    var playerX: Double = 0          // -1.15...1.15
    var speed: Double = 0            // 0...1
    var distance: Double = 0
    var curve: Double = 0
    var steerVisual: Double = 0
    var cars: [TrafficCar] = []
    var spawnTimer: Double = 0
    var lastTime: Date?
    var aWasPressed = false
    var gyroZero: Double? = nil
    var gyroSteer: Double = 0
    var nitro: Double = 0.5        // 0...1
    var nitroActive = false
    var shake: Double = 0
    @Published var gyroDiag = "陀螺: --"
    var motionAttached = false
    var mGx = 0.0, mGy = 0.0, mGz = 0.0
    var mUaX = 0.0, mUaY = 0.0, mUaZ = 0.0
    var mRrX = 0.0, mRrY = 0.0, mRrZ = 0.0
    var mAccX = 0.0, mAccY = 0.0, mAccZ = 0.0
    var motionCallbacks = 0
    let palette = ["car-blue", "car-yellow", "car-green"]

    func reset() {
        playerX = 0; speed = 0; distance = 0; curve = 0
        cars = []; spawnTimer = 0.5; score = 0
        crashed = false; running = true
        SoundEngine.shared.start(); SoundEngine.shared.beep()
        gyroZero = nil; gyroSteer = 0; nitro = 0.5; nitroActive = false
    }

    func update(now: Date) {
        let dt = min(0.05, lastTime.map { now.timeIntervalSince($0) } ?? 0.016)
        lastTime = now
        pollController(dt: dt)
        guard running else { return }

        distance += speed * dt * 60
        score = Int(distance)
        curve = sin(distance * 0.012) * 0.9 + sin(distance * 0.004) * 0.6
        playerX -= curve * speed * dt * 0.35
        playerX = max(-1.25, min(1.25, playerX))
        if abs(playerX) > 1.02 { speed = max(0.25, speed - dt * 0.8) }  // off-road drag

        spawnTimer -= dt * (0.4 + speed)
        if spawnTimer <= 0 {
            spawnTimer = Double.random(in: 0.45...0.9)
            let lane = [-0.66, 0.0, 0.66].randomElement()!
            if !cars.contains(where: { $0.z > 0.85 && abs($0.lane - lane) < 0.1 }) {
                cars.append(TrafficCar(lane: lane, z: 1.0,
                                       speed: Double.random(in: 0.25...0.45),
                                       sprite: palette.randomElement()!))
            }
        }
        for i in cars.indices {
            cars[i].z -= (speed - cars[i].speed * 0.45) * dt * 0.85
        }
        let before = cars.count
        cars.removeAll { $0.z < -0.08 }
        if cars.count < before && running { nitro = min(1, nitro + 0.18); SoundEngine.shared.whoosh() }
        if !nitroActive { nitro = min(1, nitro + dt * 0.02) }
        for car in cars where car.z < 0.055 && car.z > -0.02 {
            if abs(car.lane - playerX) < 0.34 {
                crashed = true; running = false; SoundEngine.shared.crash()
                if score > best {
                    best = score
                    UserDefaults.standard.set(best, forKey: "racerBest")
                }
            }
        }
        SoundEngine.shared.speedRatio = speed
        SoundEngine.shared.nitroOn = nitroActive
        SoundEngine.shared.running = running
        objectWillChange.send()
    }

    private func pollController(dt: Double) {
        guard let pad = GCController.current?.extendedGamepad
                ?? GCController.controllers().first?.extendedGamepad else { return }
        let a = pad.buttonA.isPressed
        if a && !aWasPressed && !running { reset() }
        aWasPressed = a
        // Gyro: attach valueChangedHandler once (polling gravity stays 0 on Switch-mode pads)
        let gyroCtl = GCController.controllers().first { $0.extendedGamepad != nil && $0.motion != nil }
        if let motion = gyroCtl?.motion {
            if !motionAttached {
                motionAttached = true
                motion.sensorsActive = true
                motion.valueChangedHandler = { [weak self] m in
                    guard let self else { return }
                    self.motionCallbacks += 1
                    self.mGx = m.gravity.x; self.mGy = m.gravity.y; self.mGz = m.gravity.z
                    self.mUaX = m.userAcceleration.x; self.mUaY = m.userAcceleration.y; self.mUaZ = m.userAcceleration.z
                    self.mRrX = m.rotationRate.x; self.mRrY = m.rotationRate.y; self.mRrZ = m.rotationRate.z
                    self.mAccX = m.acceleration.x; self.mAccY = m.acceleration.y; self.mAccZ = m.acceleration.z
                }
            }
            gyroDiag = String(format: "陀螺 %@ 回调=%d g=(%.2f,%.2f,%.2f) ua=(%.2f,%.2f,%.2f) rr=(%.2f,%.2f,%.2f) acc=(%.2f,%.2f,%.2f)",
                              gyroCtl?.vendorName ?? "手柄", motionCallbacks,
                              mGx, mGy, mGz, mUaX, mUaY, mUaZ, mRrX, mRrY, mRrZ, mAccX, mAccY, mAccZ)
        } else {
            gyroDiag = "陀螺: 手柄无motion（检查S档）"
        }
        guard running else { return }
        let stick = Double(pad.leftThumbstick.xAxis.value)
        let dpad = Double(pad.dpad.xAxis.value)
        var steer = abs(stick) > 0.12 ? stick : dpad
        // Gyro steering: gravity tilt if available, else ua/rr integral with spring to center
        if gyroCtl?.motion != nil {
            if mGx != 0 || mGy != 0 || mGz != 0 {
                if gyroZero == nil { gyroZero = mGx }
                let raw = -(mGx - (gyroZero ?? 0)) * 4.5
                let target = max(-1.0, min(1.0, abs(raw) < 0.02 ? 0 : raw))
                gyroSteer += (target - gyroSteer) * 0.35
            } else {
                let drive = -(mUaX * 3.0 + mRrY * 0.8)
                gyroSteer += drive * dt * 2.2
                gyroSteer += (0 - gyroSteer) * dt * 1.6
                gyroSteer = max(-1.0, min(1.0, gyroSteer))
            }
            if abs(stick) <= 0.12 && dpad == 0 { steer = gyroSteer }
        }
        steerVisual = steer
        playerX += steer * dt * (1.3 + speed * 1.5)
        let throttle = Double(pad.rightTrigger.value)
        let brake = Double(pad.leftTrigger.value)
        nitroActive = (pad.buttonX.isPressed || pad.rightShoulder.isPressed) && nitro > 0.01 && speed > 0.3
        if nitroActive {
            nitro = max(0, nitro - dt * 0.38)
            speed = min(1.38, speed + dt * 0.85)
            shake = Double.random(in: -1...1)
        } else {
            // Auto cruise: accelerate to 0.85 hands-free, RT pushes to 1.0
            let cruise = throttle > 0.05 ? 1.0 : 0.85
            if speed < cruise { speed = min(cruise, speed + dt * 0.55) }
            else if speed > cruise && !nitroActive { speed = max(cruise, speed - dt * 0.25) }
        }
        if brake > 0.05 { speed = max(0.0, speed - brake * dt * 1.1) }
        if pad.buttonB.isPressed { speed = max(0.0, speed - dt * 1.4) }
    }
}

struct ContentView: View {
    @StateObject private var game = GameState()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            ZStack {
                Canvas { ctx, size in
                    draw(ctx: &ctx, size: size)
                }
                .onChange(of: timeline.date) { _, date in game.update(now: date) }
                hud
                if !game.running { overlay }
            }
        }
        .ignoresSafeArea()
        .focusable()
        .onTapGesture { if !game.running { game.reset() } }
    }

    private var hud: some View {
        VStack {
            HStack {
                Text("得分 \(game.score)").font(.system(size: 34, weight: .bold))
                Spacer()
                Text("最佳 \(game.best)").font(.system(size: 30, weight: .semibold))
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Text("\(Int(game.speed * 240)) km/h")
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.25)).frame(width: 220, height: 16)
                        Capsule().fill(game.nitroActive ? Color.orange : Color.cyan)
                            .frame(width: 220 * game.nitro, height: 16)
                    }
                    Text("氮气 X").font(.system(size: 22, weight: .bold)).foregroundStyle(.cyan)
                }
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(.white)
            .shadow(radius: 4)
            .padding(.horizontal, 60)
            .padding(.top, 36)
            Spacer()
            Text(game.gyroDiag).font(.system(size: 17, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8)).padding(.bottom, 24)
        }
    }

    private var overlay: some View {
        VStack(spacing: 22) {
            Text(game.crashed ? "撞车了！" : "极速赛车")
                .font(.system(size: 84, weight: .heavy, design: .rounded))
            if game.crashed {
                Text("得分 \(game.score)　最佳 \(game.best)")
                    .font(.system(size: 38, weight: .semibold))
            }
            Text("手柄：倾斜转向　RT 油门　LT 刹车　X 氮气")
                .font(.system(size: 34))
            Text(game.crashed ? "按 A 键再来一局" : "按 A 键开始")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(.yellow)
        }
        .foregroundStyle(.white)
        .padding(50)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 32))
    }

    // MARK: - Drawing

    private func draw(ctx: inout GraphicsContext, size: CGSize) {
        let w = size.width, h = size.height
        let horizon = h * 0.62
        // Scenic background image with parallax shift
        let shift = -game.playerX * w * 0.045 - game.curve * w * 0.03
            - sin(game.distance * 0.01) * w * 0.015
        let bob = sin(game.distance * 0.9) * game.speed * 3
        ctx.draw(Image("bg"), in: CGRect(x: -w * 0.06 + shift, y: bob - 6, width: w * 1.12, height: h + 12))

        // Road segments from horizon to bottom
        let segments = 128
        let roadHalfBottom = w * 0.34
        for i in 0..<segments {
            let t0 = Double(i) / Double(segments)
            let t1 = Double(i + 1) / Double(segments)
            let y0 = horizon + pow(t0, 2.1) * (h - horizon)
            let y1 = horizon + pow(t1, 2.1) * (h - horizon)
            let worldZ = -game.distance * 0.06 + t0 * 6
            let bend = sin(worldZ * 0.35) * 0.55 + sin(worldZ * 0.12) * 0.4
            let cx0 = w / 2 + (bend - game.playerX * 1.15) * roadHalfBottom * pow(t0, 1.4)
            let cx1 = w / 2 + (bend - game.playerX * 1.15) * roadHalfBottom * pow(t1, 1.4)
            let half0 = roadHalfBottom * pow(t0, 1.15) + 6
            let half1 = roadHalfBottom * pow(t1, 1.15) + 6
            let band = Int(floor(worldZ * 10)) % 2 == 0
            // Grass stripes
            if band {
                ctx.fill(Path(CGRect(x: 0, y: y0, width: w, height: y1 - y0 + 1)),
                         with: .color(.black.opacity(0.13)))
            }
            // Rumble strips
            var strip = Path()
            strip.move(to: CGPoint(x: cx0 - half0 * 1.09, y: y0))
            strip.addLine(to: CGPoint(x: cx0 + half0 * 1.09, y: y0))
            strip.addLine(to: CGPoint(x: cx1 + half1 * 1.09, y: y1))
            strip.addLine(to: CGPoint(x: cx1 - half1 * 1.09, y: y1))
            strip.closeSubpath()
            ctx.fill(strip, with: .color(band ? .red : .white))
            // Asphalt
            var road = Path()
            road.move(to: CGPoint(x: cx0 - half0, y: y0))
            road.addLine(to: CGPoint(x: cx0 + half0, y: y0))
            road.addLine(to: CGPoint(x: cx1 + half1, y: y1))
            road.addLine(to: CGPoint(x: cx1 - half1, y: y1))
            road.closeSubpath()
            ctx.fill(road, with: .color(band ? Color(white: 0.24) : Color(white: 0.28)))
            // Asphalt speckle texture
            if t1 > 0.25 {
                for k in 0..<6 {
                    let seed = Double((Int(floor(worldZ * 10)) * 37 + k * 61) % 100) / 100
                    let sx = cx0 + (seed * 2 - 1) * half0 * 0.92
                    let ss = max(1.0, half0 * 0.012)
                    ctx.fill(Path(CGRect(x: sx, y: y0, width: ss, height: ss)),
                             with: .color(.white.opacity(0.08)))
                }
            }
            // Edge lines
            for side in [-1.0, 1.0] {
                var edge = Path()
                edge.move(to: CGPoint(x: cx0 + side * half0 * 0.97, y: y0))
                edge.addLine(to: CGPoint(x: cx1 + side * half1 * 0.97, y: y1))
                ctx.stroke(edge, with: .color(.white.opacity(0.85)),
                           lineWidth: max(1.0, half1 * 0.02))
            }
            // Lane lines
            if band {
                for laneX in [-0.333, 0.333] {
                    var line = Path()
                    let lw0 = max(1.5, half0 * 0.018), lw1 = max(2.0, half1 * 0.018)
                    line.move(to: CGPoint(x: cx0 + laneX * half0 - lw0, y: y0))
                    line.addLine(to: CGPoint(x: cx0 + laneX * half0 + lw0, y: y0))
                    line.addLine(to: CGPoint(x: cx1 + laneX * half1 + lw1, y: y1))
                    line.addLine(to: CGPoint(x: cx1 + laneX * half1 - lw1, y: y1))
                    line.closeSubpath()
                    ctx.fill(line, with: .color(.white.opacity(0.9)))
                }
            }
        }

        // Roadside lamps & trees
        for i in 0..<segments {
            let t = Double(i) / Double(segments)
            let worldZ = -game.distance * 0.06 + t * 6
            let idx = Int(floor(worldZ * 10))
            guard idx % 2 == 0, t > 0.04 else { continue }
            let y = horizon + pow(t, 2.1) * (h - horizon)
            let bend = sin(worldZ * 0.35) * 0.55 + sin(worldZ * 0.12) * 0.4
            let cx = w / 2 + (bend - game.playerX * 1.15) * roadHalfBottom * pow(t, 1.4)
            let half = roadHalfBottom * pow(t, 1.15) + 6
            let sc = pow(t, 1.2)
            for side in [-1.0, 1.0] {
                let x = cx + side * half * 1.28
                if idx % 4 == 0 {
                    // Lamp post
                    let lh = 150 * sc + 6
                    ctx.fill(Path(CGRect(x: x - 2 * sc - 1, y: y - lh, width: 4 * sc + 2, height: lh)),
                             with: .color(Color(white: 0.25)))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 9 * sc - 2, y: y - lh - 9 * sc,
                                                    width: 18 * sc + 4, height: 18 * sc + 4)),
                             with: .color(.yellow.opacity(0.9)))
                } else {
                    // Tree
                    let th = 120 * sc + 5
                    ctx.fill(Path(CGRect(x: x - 3 * sc - 1, y: y - th * 0.4, width: 6 * sc + 2, height: th * 0.4)),
                             with: .color(Color(red: 0.35, green: 0.22, blue: 0.12)))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - th * 0.32, y: y - th, width: th * 0.64, height: th * 0.72)),
                             with: .color(Color(red: 0.1, green: 0.4, blue: 0.18)))
                }
            }
        }

        // Traffic cars (far to near)
        for car in game.cars.sorted(by: { $0.z > $1.z }) {
            let t = 1 - car.z
            guard t > 0.02 else { continue }
            let y = horizon + pow(t, 2.1) * (h - horizon)
            let worldZ = -game.distance * 0.06 + t * 6
            let bend = sin(worldZ * 0.35) * 0.55 + sin(worldZ * 0.12) * 0.4
            let cx = w / 2 + (bend - game.playerX * 1.15) * roadHalfBottom * pow(t, 1.4)
            let half = roadHalfBottom * pow(t, 1.15) + 6
            let carW = half * 0.52
            let carH = carW * 0.62
            drawCar(ctx: &ctx, center: CGPoint(x: cx + car.lane * half, y: y),
                    width: carW, height: carH, sprite: car.sprite, tilt: 0)
        }

        // Player car
        let pw = w * 0.19, ph = pw * 0.58
        if game.nitroActive {
            for sx in [-0.28, 0.28] {
                let fx = w / 2 + game.steerVisual * 26 + sx * pw
                let fl = ph * Double.random(in: 0.9...1.5)
                var flame = Path()
                flame.move(to: CGPoint(x: fx - pw * 0.07, y: h * 0.9 + ph * 0.42))
                flame.addLine(to: CGPoint(x: fx + pw * 0.07, y: h * 0.9 + ph * 0.42))
                flame.addLine(to: CGPoint(x: fx, y: h * 0.9 + ph * 0.42 + fl))
                flame.closeSubpath()
                ctx.fill(flame, with: .linearGradient(Gradient(colors: [.cyan, .blue.opacity(0)]),
                                                      startPoint: CGPoint(x: fx, y: h * 0.9),
                                                      endPoint: CGPoint(x: fx, y: h * 0.9 + fl)))
            }
            // Speed lines
            for i in 0..<14 {
                let lx = Double((i * 173) % 100) / 100 * w
                let ly = Double((i * 269 + Int(game.distance * 14)) % 100) / 100 * h
                ctx.fill(Path(CGRect(x: lx, y: ly, width: 3, height: 90)),
                         with: .color(.white.opacity(0.35)))
            }
        }
        drawCar(ctx: &ctx,
                center: CGPoint(x: w / 2 + game.steerVisual * 26 + (game.nitroActive ? game.shake * 3 : 0), y: h * 0.9 + sin(game.distance * 2.2) * game.speed * 4),
                width: pw, height: ph, sprite: "car-red", tilt: game.steerVisual * 0.05)
        // Vignette
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)),
                 with: .radialGradient(Gradient(colors: [.clear, .black.opacity(0.32)]),
                                       center: CGPoint(x: w / 2, y: h / 2),
                                       startRadius: w * 0.42, endRadius: w * 0.78))
    }

    private func drawCar(ctx: inout GraphicsContext, center: CGPoint,
                         width: Double, height: Double, sprite: String, tilt: Double) {
        var c = ctx
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: .radians(tilt))
        let w = width, h = height
        c.fill(Path(ellipseIn: CGRect(x: -w * 0.52, y: h * 0.3, width: w * 1.04, height: h * 0.28)),
               with: .color(.black.opacity(0.4)))
        let img = Image(sprite)
        c.draw(img, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
    }
}
