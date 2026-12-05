import Foundation
import ParalluxKit
import Testing

@Test func anArchivedGoLogListsAndReadsLikeALegacyReport() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let name = "2026-01-02T03-04-05"
    let archive = root.appendingPathComponent(name)
    try fm.createDirectory(at: archive, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let leaf = archive.appendingPathComponent("go.log")
    let legacy = root.appendingPathComponent("legacy.log")
    try Data("trace".utf8).write(to: leaf)
    try Data("old".utf8).write(to: legacy)
    let modified = Date(timeIntervalSince1970: 1_800_000_000)
    try fm.setAttributes([.modificationDate: modified], ofItemAtPath: leaf.path)
    try fm.setAttributes([.modificationDate: modified.addingTimeInterval(-1)], ofItemAtPath: legacy.path)
    let incomplete = root.appendingPathComponent("incomplete")
    try fm.createDirectory(at: incomplete, withIntermediateDirectories: false)
    try Data("not a log".utf8).write(to: incomplete.appendingPathComponent("configuration.json"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: archive)
    try fm.createSymbolicLink(at: incomplete.appendingPathComponent("go.log"), withDestinationURL: leaf)

    let entries = CrashReportCatalog.list(in: root)
    #expect(entries.map(\.name) == [name, "legacy.log"])
    #expect(entries.first?.size == 5)
    #expect(entries.first?.modified == modified)
    #expect(CrashReportCatalog.list(in: root, limit: 1).map(\.name) == [name])
    let report = try CrashReportCatalog.read(name, in: root, limit: 3)
    #expect(report.name == name && report.text == "tra" && report.truncated)
    #expect(try CrashReportCatalog.read(name, in: root, limit: 5).truncated == false)
    #expect(throws: CrashReportCatalog.Failure.notFound) { try CrashReportCatalog.read("alias", in: root) }
    #expect(throws: CrashReportCatalog.Failure.notFound) { try CrashReportCatalog.read("incomplete", in: root) }
}
