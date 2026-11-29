@testable import AppBundle
import Common
import Darwin
import Foundation
import os
import XCTest

/// A connected socket pair: the raw fd stands in for a hostile client that writes bytes by hand,
/// `conn` is the side under test. No listener needed.
private func socketPair() -> (peerFd: Int32, conn: UnixSocketConnection) {
    var fds: [Int32] = [0, 0]
    check(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    return (fds[0], UnixSocketConnection(fd: fds[1]))
}

/// Write a length prefix with no payload behind it, the way a hostile client would.
private func writeRawHeader(_ fd: Int32, _ len: UInt32) {
    var beLen = len.bigEndian
    check(withUnsafeBytes(of: &beLen) { Darwin.write(fd, $0.baseAddress, 4) } == 4)
}

final class UnixSocketTest: XCTestCase {
    func testRoundTrip() throws {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        UnixSocketConnection(fd: peerFd).sendMessage(Data("hello".utf8))
        assertEquals(try conn.recvMessage(), Data("hello".utf8))
    }

    func testRejectsOversizedFrameHeader() {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        conn.setFrameTimeout(seconds: 1) // so an unguarded read fails instead of hanging the suite
        writeRawHeader(peerFd, UnixSocketConnection.maxFrameSize + 1)
        assertThrowsFrameTooLarge { try conn.recvMessage() }
    }

    func testRejectsMaxUInt32FrameHeader() {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        conn.setFrameTimeout(seconds: 1)
        writeRawHeader(peerFd, UInt32.max) // uncapped, this reserves 4 GiB
        assertThrowsFrameTooLarge { try conn.recvMessage() }
    }

    func testAcceptsHeaderAtTheLimit() throws {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        conn.setFrameTimeout(.milliseconds(200))
        writeRawHeader(peerFd, UnixSocketConnection.maxFrameSize)
        // Legal header, so we wait for the (never sent) payload and time out rather than throw.
        assertNil(try conn.recvMessage())
    }

    func testReadTimeoutEndsASilentConnection() throws {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        conn.setFrameTimeout(.milliseconds(200))
        let start = Date()
        assertNil(try conn.recvMessage()) // client connected and never spoke
        assertTrue(Date().timeIntervalSince(start) < 10)
    }

    /// The peer would refuse it anyway, and past 4 GiB `UInt32(data.count)` traps.
    func testAnOversizeFrameIsRefusedBeforeAnythingIsWritten() {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        assertFalse(conn.sendMessage(Data(count: Int(UnixSocketConnection.maxFrameSize) + 1)))
        var byte: UInt8 = 0
        assertEquals(recv(peerFd, &byte, 1, MSG_DONTWAIT), -1) // not even the header
        assertEquals(errno, EAGAIN)
    }

    func testWriteToAPeerThatHungUpFailsInsteadOfRaisingSigpipe() {
        let (peerFd, conn) = socketPair()
        defer { conn.close() }
        Darwin.close(peerFd) // the CLI was Ctrl-C'd before the reply
        // Without SO_NOSIGPIPE this write kills the whole process, test runner included.
        assertFalse(conn.sendMessage(Data("reply".utf8)))
    }

    /// SO_RCVTIMEO alone restarts on every `read`, so a client that always has one more byte on the
    /// way keeps the connection for as long as it likes without ever finishing a frame.
    func testFrameTimeoutCoversTheWholeFrameNotEachRead() throws {
        let (peerFd, conn) = socketPair()
        defer { conn.close() }
        _ = UnixSocketConnection(fd: peerFd) // SO_NOSIGPIPE: the last drip lands after we hang up
        conn.setFrameTimeout(.milliseconds(200)) // twice the drip interval, so a per-read deadline would never fire
        writeRawHeader(peerFd, 40)
        Thread.detachNewThread {
            var byte: UInt8 = 0
            while Darwin.write(peerFd, &byte, 1) == 1 { usleep(100_000) } // 4 s for the whole frame
            Darwin.close(peerFd)
        }
        assertNil(try conn.recvMessage())
    }

    /// The reply is bigger than the socket buffer and the client stopped reading, so `write` blocks.
    /// Unbounded, that connection never ends.
    func testSendGivesUpOnAClientThatNeverReads() {
        let (peerFd, conn) = socketPair()
        defer { Darwin.close(peerFd); conn.close() }
        conn.setFrameTimeout(.milliseconds(200))
        let gaveUp = expectation(description: "sendMessage returned false")
        Thread.detachNewThread {
            if !conn.sendMessage(Data(count: 4 << 20)) { gaveUp.fulfill() }
        }
        wait(for: [gaveUp], timeout: 5)
    }

    /// There is no second account to test with, so the expected uid stands in: from either end, a
    /// peer that isn't it gets nothing.
    func testConnectRefusesAServerRunByAnotherUser() throws {
        let path = "/tmp/aerospork-test-\(getpid())-\(UInt32.random(in: 0 ... .max)).sock"
        let listener = try XCTUnwrap(UnixSocketListener.bind(to: path))
        defer { listener.close(); unlink(path) }
        assertNil(UnixSocketConnection.connect(to: path, peerUid: geteuid() + 1))
        let sameUser = try XCTUnwrap(UnixSocketConnection.connect(to: path))
        sameUser.close()
    }

    func testAcceptRefusesAClientRunByAnotherUser() throws {
        let path = "/tmp/aerospork-test-\(getpid())-\(UInt32.random(in: 0 ... .max)).sock"
        let listener = try XCTUnwrap(UnixSocketListener.bind(to: path))
        defer { listener.close(); unlink(path) }
        let first = try XCTUnwrap(UnixSocketConnection.connect(to: path))
        defer { first.close() }
        assertNil(listener.accept(peerUid: geteuid() + 1))
        let second = try XCTUnwrap(UnixSocketConnection.connect(to: path))
        defer { second.close() }
        let accepted = try XCTUnwrap(listener.accept())
        accepted.close()
    }

    /// In /tmp another account can create the path first, and then the server can neither remove nor
    /// bind it. The per-user temporary directory is writable by this account alone.
    func testTheSocketIsWhereNoOtherAccountCanWrite() throws {
        let paths = cliSocketPaths(appId: "com.wbs.aerospork.debug")
        assertEquals(paths.count, 2)
        let primary = try XCTUnwrap(paths.first)
        XCTAssertFalse(primary.hasPrefix("/tmp/") || primary.hasPrefix("/private/tmp/"), primary)
        XCTAssertLessThan(primary.utf8.count, unixSocketPathCapacity, "too long for sun_path")
        var info = stat()
        assertEquals(stat((primary as NSString).deletingLastPathComponent, &info), 0)
        assertEquals(info.st_uid, geteuid())
        assertEquals(info.st_mode & 0o077, 0, additionalMsg: "the directory is open to other accounts")
        // Both ends call the same function, so they agree as long as it answers the same each time.
        assertEquals(cliSocketPaths(appId: "com.wbs.aerospork.debug"), paths)
        assertEquals(paths.last, legacyCliSocketPath(appId: "com.wbs.aerospork.debug"))
    }

    /// An older server listens only on the old path. A CLI that tried only the new one would report it
    /// as not running.
    func testTheCliFallsBackToTheOldPathWhenTheNewOneIsAbsent() throws {
        let dir = NSTemporaryDirectory()
        let missing = dir + "aerospork-test-missing-\(getpid()).sock"
        let old = dir + "aerospork-test-old-\(getpid())-\(UInt32.random(in: 0 ... .max)).sock"
        let listener = try XCTUnwrap(UnixSocketListener.bind(to: old))
        defer { listener.close(); unlink(old) }
        let client = try XCTUnwrap(UnixSocketConnection.connect(toFirstOf: [missing, old]))
        client.close()
        assertNil(UnixSocketConnection.connect(toFirstOf: [missing, old], peerUid: geteuid() + 1))
    }

    /// Scripts that name the old path keep working: the server listens on both.
    func testTheServerListensOnEveryPathItIsGiven() async throws {
        let dir = NSTemporaryDirectory()
        let paths = (0 ..< 2).map { dir + "aerospork-test-\(getpid())-\($0)-\(UInt32.random(in: 0 ... .max)).sock" }
        defer { paths.forEach { unlink($0) } }
        startUnixSocketServer(socketFiles: paths)
        for path in paths {
            var client: UnixSocketConnection? = nil
            for _ in 0 ..< 100 where client == nil {
                client = UnixSocketConnection.connect(to: path)
                if client == nil { try await Task.sleep(for: .milliseconds(10)) }
            }
            XCTAssertNotNil(client, "nothing listens on \(path)")
            client?.close()
        }
    }

    func testAcceptBackoffRetriesOnceAtOnceThenPauses() {
        assertNil(acceptBackoff(consecutiveFailures: 1)) // EINTR, or one peer run by another user
        assertEquals(acceptBackoff(consecutiveFailures: 2), .milliseconds(100))
        assertEquals(acceptBackoff(consecutiveFailures: 1000), .milliseconds(100))
    }

    /// An accept that always fails stands in for EMFILE. Without the backoff the loop calls it
    /// millions of times in the window.
    func testAcceptLoopDoesNotSpinWhenAcceptKeepsFailing() {
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let exited = DispatchSemaphore(value: 0)
        let loop = Thread {
            acceptConnections({ calls.withLock { $0 += 1 }; return nil }) { _ in XCTFail("nothing was accepted") }
            exited.signal()
        }
        loop.start()
        usleep(300_000)
        let callsIn300ms = calls.withLock { $0 }
        loop.cancel()
        assertEquals(exited.wait(timeout: .now() + 2), .success)
        XCTAssertGreaterThanOrEqual(callsIn300ms, 2, "the first failure retries at once")
        XCTAssertLessThanOrEqual(callsIn300ms, 10, "accept calls in 300 ms")
    }

    private func assertThrowsFrameTooLarge(_ body: () throws -> Data?, file: StaticString = #filePath, line: UInt = #line) {
        do {
            _ = try body()
            XCTFail("Expected UnixSocketError.frameTooLarge", file: file, line: line)
        } catch let e as UnixSocketError {
            if case .frameTooLarge = e { return }
            XCTFail("Unexpected \(e)", file: file, line: line)
        } catch {
            XCTFail("Unexpected \(error)", file: file, line: line)
        }
    }
}
