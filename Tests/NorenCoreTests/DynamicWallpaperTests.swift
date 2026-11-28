import Foundation
import NorenCore
import Testing

@Suite struct DynamicWallpaperTests {
  @Test func `images go in the file in the order they show in the day`() throws {
    let wallpaper = try DynamicWallpaper(arguments: [
      "20:00=night.png", "06:30=dawn.png", "12:00=noon.png",
    ])

    #expect(wallpaper.images == ["dawn.png", "noon.png", "night.png"])
  }

  @Test func `an image named at two times is stored once`() throws {
    let wallpaper = try DynamicWallpaper(arguments: [
      "00:00=night.png", "07:00=day.png", "19:00=night.png",
    ])

    #expect(wallpaper.images == ["night.png", "day.png"])
    #expect(wallpaper.schedule.frame(at: 0.9) == 0)
  }

  @Test func `each image shows from its time until the next`() throws {
    let wallpaper = try DynamicWallpaper(arguments: ["06:00=day.png", "18:00=night.png"])

    #expect(wallpaper.schedule.frame(at: 0.5) == 0)
    #expect(wallpaper.schedule.frame(at: 0.1) == 1)
  }

  @Test func `the schedule reads back from the tag it writes`() throws {
    let wallpaper = try DynamicWallpaper(arguments: ["06:30=dawn.png", "17:00=dusk.png"])

    let read = try #require(WallpaperSchedule(h24: wallpaper.schedule.h24))

    #expect(
      read.changes == [
        .init(start: 0.2708333333333333, frame: 0), .init(start: 0.7083333333333334, frame: 1),
      ])
  }

  // macOS's own six-frame wallpaper (WallpaperScheduleTests.sixFrames) has ap = {l: 2, d: 5}
  @Test func `the tag names the noon frame for Light and the midnight frame for Dark`() throws {
    let wallpaper = try DynamicWallpaper(arguments: [
      "06:30=1.png", "08:00=2.png", "11:00=3.png", "17:00=4.png", "19:00=5.png", "20:00=6.png",
    ])

    let data = try #require(Data(base64Encoded: wallpaper.schedule.h24))
    let list = try #require(
      PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

    #expect(list["ap"] as? [String: Int] == ["l": 2, "d": 5])
  }

  @Test func `the apr tag names the same frames, for macOS 14 and later`() throws {
    let wallpaper = try DynamicWallpaper(arguments: [
      "06:30=1.png", "08:00=2.png", "11:00=3.png", "17:00=4.png", "19:00=5.png", "20:00=6.png",
    ])

    let data = try #require(Data(base64Encoded: wallpaper.schedule.apr))
    let appearance = try PropertyListSerialization.propertyList(from: data, format: nil)

    #expect(appearance as? [String: Int] == ["l": 2, "d": 5])
  }

  @Test(arguments: ["dawn.png", "6.30=dawn.png", "24:00=dawn.png", "06:60=dawn.png", "06:30"])
  func `an argument that is not HH:MM=IMAGE is refused, named`(argument: String) {
    let error = #expect(throws: DynamicWallpaper.ArgumentError.self) {
      try DynamicWallpaper(arguments: [argument])
    }

    #expect(error?.description == "not HH:MM=IMAGE: \(argument)")
  }

  @Test func `two images at one time are refused`() {
    let error = #expect(throws: DynamicWallpaper.ArgumentError.self) {
      try DynamicWallpaper(arguments: ["06:00=a.png", "6:00=b.png"])
    }

    #expect(error?.description == "two images at 6:00")
  }

  @Test func `no images are refused`() {
    let error = #expect(throws: DynamicWallpaper.ArgumentError.self) {
      try DynamicWallpaper(arguments: [])
    }

    #expect(error?.description == "no images")
  }
}
