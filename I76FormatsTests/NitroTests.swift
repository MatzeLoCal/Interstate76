import I76Formats
import I76World
import Testing
import simd

/// The Nitro Pack's own weapons, on made-up ground against the made-up car of the other tests.
@Suite(.enabled(if: TestData.nitroFolder != nil, "needs the Nitro Pack in I76_NITRO"))
struct NitroTests {
    private static func weapon(_ file: String) throws -> WeaponDefinition { try WeaponDefinition(try TestData.nitroFiles().read(file + ".gdf")) }

    private static func place(_ x: Float, _ y: Float, _ z: Float, yaw: Float = 0) -> Transform {
        var place = Transform(aboutY: yaw * .pi / 180)
        place.columns.3 = SIMD4(x, y, z, 1)
        return place
    }

    private static func car(_ weapons: [FittedWeapon] = [], specials: [Special] = [], x: Float = 2000, z: Float = 2000) throws -> SceneCar {
        SceneCar(name: "test", spec: try DrivingTests.spec(), weapons: weapons, specials: specials, start: place(x, 100, z))
    }

    private static func fitted(_ file: String) throws -> FittedWeapon {
        let weapon = try weapon(file), aim: FittedWeapon.Aim = weapon.kind == .dropper ? .back : .front
        let mount = weapon.kind == .dropper ? place(0, 0.4, -2.5, yaw: 180) : place(0, 1, 1)
        return FittedWeapon(weapon, row: 0, aim: aim, mount: mount)
    }

    private static func run(_ drive: inout Drive, _ seconds: Float, _ controls: Controls = Controls(), until: (Drive) -> Bool = { _ in false }) {
        for _ in 0..<Int((seconds / Drive.step).rounded()) where !until(drive) { drive.step(controls) }
    }

    private static func trigger() -> Controls {
        var controls = Controls(throttle: 0, steering: 0)
        controls.fire = true
        return controls
    }

    private static func lost(_ car: Car) -> Int {
        let c = car.condition
        return (c.armour + c.chassis + [c.engine, c.suspension, c.brakes] + c.tyres.compactMap(\.self)).reduce(0) { $0 + $1.new - $1.left }
    }

    @Test func theFilesDescribeTheNewWeapons() throws {
        let caltrops = try Self.weapon("gcaltrop"), chemical = try Self.weapon("ggchem"), forget = try Self.weapon("gs4get"), ball = try Self.weapon("gsball")
        #expect(caltrops.kind == .dropper && caltrops.projectile.kind == .caltrops && caltrops.life == 20)
        #expect(chemical.kind == .mortar && chemical.projectile.kind == .chemical && chemical.damage == 45 && chemical.projectile.gravity == 4)
        #expect(forget.kind == .missile && forget.projectile.kind == .forgetMeNot && forget.damage == 205 && forget.projectile.topSpeed == 125)
        #expect(ball.kind == .missile && ball.projectile.kind == .ballOfFlame && ball.damage == 80 && ball.projectile.damage == .fire)
    }

    /// The Ball O'Flame is the six pictures of its model's surface.
    @Test func theBallOfFlameIsAPicture() throws {
        var builder = ModelBuilder(files: try TestData.nitroFiles())
        let sprite = try #require(try builder.sprite(try Self.weapon("gsball").projectile.parts))
        #expect(sprite.pictures == (1...6).map { "xfs1_10\($0)" })
        #expect(sprite.high.x > sprite.low.x && sprite.high.y > sprite.low.y)
    }

    /// Without tyre covers the first touch bursts a tyre; with them it keeps three quarters of its points.
    @Test func caltropsBurstTyres() throws {
        for covered in [false, true] {
            var drive = Drive(try Self.car([try Self.fitted("gcaltrop")], specials: covered ? [.tyreCover] : []), on: try DrivingTests.ground())
            drive.step(Self.trigger())
            Self.run(&drive, 3)
            #expect(drive.lying.count == 1 && Self.lost(drive.car) == 0)
            drive.reverse()
            Self.run(&drive, 5, Controls(throttle: 0.5, steering: 0)) { drive in drive.car.condition.tyres.contains { ($0?.share ?? 1) < 1 } }
            let condition = drive.car.condition, touched = try #require(condition.tyres.indices.first { (condition.tyres[$0]?.share ?? 1) < 1 })
            let tyre = try #require(condition.tyres[touched])
            print("measured: \(covered ? "with" : "without") covers the tyre has \(tyre.left) of \(tyre.new) after the first touch")
            #expect(condition.isFlat(touched) == !covered)
            #expect(covered ? tyre.share == 0.75 : tyre.left == 25 && tyre.new == 100)
            #expect(drive.lying.count == 1, "they stay")
        }
    }

    /// It flies to the car like the radar missile, but no target has to be chosen: it takes the car in front.
    @Test func theForgetMeNotFindsTheCarInFront() throws {
        var drive = Drive(try Self.car([try Self.fitted("gs4get")]), others: [try Self.car(x: 2020, z: 2100)], on: try DrivingTests.ground())
        drive.step(Self.trigger())
        Self.run(&drive, 8) { $0.hits > 0 }
        #expect(Self.lost(drive.otherCars[0]) > 0)
    }

    /// The shell lies where it comes down, gives off gas and hurts every car on it until its life is over.
    @Test func aChemicalShellStays() throws {
        var drive = Drive(try Self.car([try Self.fitted("ggchem")]), others: [try Self.car(z: 2080)], on: try DrivingTests.ground())
        drive.targetNearest()
        drive.step(Self.trigger())
        Self.run(&drive, 8) { $0.flying.isEmpty }
        #expect(drive.flying.isEmpty && drive.lying.count == 1 && drive.lying.first?.kind == .chemical)
        let lying = try #require(drive.lying.first)
        print("measured: the shell lies \(simd_distance(SIMD2(lying.position.x, lying.position.z), SIMD2(2000, 2080))) m from the target")
        Self.run(&drive, 17)
        #expect(drive.lying.isEmpty, "it lasts as long as the shot's life")
    }
}
