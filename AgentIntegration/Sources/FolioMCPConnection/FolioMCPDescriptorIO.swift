import Darwin
import Foundation
import os

/// DispatchIO owns a duplicate descriptor, so cancellation does not close host stdio.
final class FolioMCPDescriptorIO: Sendable {
  private static let readLimit = 16_384
  private struct ReadState {
    var claimed = false
    var inFlight = false
    var readBytes = 0
    var buffered = Data()
    var finished = false
    var failure: FolioMCPConnectionError?
    var pending: CheckedContinuation<Data?, any Error>?
  }
  private let channel: DispatchIO
  private let queue: DispatchQueue
  private let readState = OSAllocatedUnfairLock(initialState: ReadState())

  init(handle: FileHandle) throws {
    let descriptor = dup(handle.fileDescriptor)
    guard descriptor >= 0 else { throw FolioMCPConnectionError.ioFailure }
    queue = DispatchQueue(label: "Folio.MCP.Descriptor", qos: .userInitiated)
    channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: queue) { _ in _ = Darwin.close(descriptor) }
    channel.setLimit(lowWater: 1); channel.setLimit(highWater: Self.readLimit)
  }

  struct Chunks: AsyncSequence, Sendable {
    typealias Element = Data
    struct AsyncIterator: AsyncIteratorProtocol {
      let owner: FolioMCPDescriptorIO
      let allowed: Bool
      mutating func next() async throws -> Data? {
        guard allowed else { throw FolioMCPConnectionError.ioFailure }
        return try await owner.readChunk()
      }
    }
    let owner: FolioMCPDescriptorIO
    let allowed: Bool
    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(owner: owner, allowed: allowed) }
  }

  func chunks() -> Chunks {
    let allowed = readState.withLock { state in
      guard !state.claimed else { return false }
      state.claimed = true; return true
    }
    return Chunks(owner: self, allowed: allowed)
  }

  /// Start at most one bounded read for consumer demand. A slow network leaves
  /// at most 16 KiB here and applies the pipe's backpressure to the SDK writer.
  private func readChunk() async throws -> Data? {
    try Task.checkCancellation()
    let result = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, any Error>) in
        let action = readState.withLock { state -> (Result<Data?, any Error>?, Bool) in
          if let failure = state.failure { return (.failure(failure), false) }
          guard state.pending == nil else { return (.failure(FolioMCPConnectionError.ioFailure), false) }
          if !state.buffered.isEmpty {
            let data = state.buffered; state.buffered = Data()
            return (.success(data), false)
          }
          if state.finished { return (.success(nil), false) }
          state.pending = continuation
          guard !state.inFlight else { return (nil, false) }
          state.inFlight = true; state.readBytes = 0
          return (nil, true)
        }
        if let result = action.0 { continuation.resume(with: result) }
        if action.1 { beginRead() }
      }
    } onCancel: { self.close() }
    try Task.checkCancellation()
    return result
  }

  private func beginRead() {
    channel.read(offset: 0, length: Self.readLimit, queue: queue) { [self] done, data, error in
      let bytes = data.map { Data($0) } ?? Data()
      let action = readState.withLock { state -> (CheckedContinuation<Data?, any Error>?, Result<Data?, any Error>?, Bool) in
        guard state.failure == nil, !state.finished else { return (nil, nil, false) }
        var continuation: CheckedContinuation<Data?, any Error>?
        var result: Result<Data?, any Error>?
        if error != 0 {
          state.failure = .ioFailure; state.inFlight = false; state.buffered = Data()
          continuation = state.pending; state.pending = nil; result = .failure(FolioMCPConnectionError.ioFailure)
          return (continuation, result, false)
        }
        state.readBytes += bytes.count
        if !bytes.isEmpty {
          if let pending = state.pending { continuation = pending; state.pending = nil; result = .success(bytes) }
          else { state.buffered.append(bytes) }
        }
        if done {
          state.inFlight = false
          state.finished = state.readBytes < Self.readLimit
          if state.finished, let pending = state.pending {
            continuation = pending; state.pending = nil; result = .success(nil)
          }
        }
        let readAgain = !state.inFlight && !state.finished && state.pending != nil
        if readAgain { state.inFlight = true; state.readBytes = 0 }
        return (continuation, result, readAgain)
      }
      if let continuation = action.0, let result = action.1 { continuation.resume(with: result) }
      if action.2 { beginRead() }
    }
  }

  func write(_ data: Data) async throws {
    let channel = channel
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: continuation)
        let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
        channel.write(offset: 0, data: bytes, queue: queue) { done, _, error in
          guard done || error != 0 else { return }
          let value = pending.withLock { current in let next = current; current = nil; return next }
          if error != 0 { value?.resume(throwing: FolioMCPConnectionError.ioFailure) }
          else { value?.resume() }
        }
      }
    } onCancel: { channel.close(flags: .stop) }
  }

  func close() {
    let pending = readState.withLock { state in
      state.failure = .closed; state.buffered = Data()
      let value = state.pending; state.pending = nil; return value
    }
    pending?.resume(throwing: FolioMCPConnectionError.closed)
    channel.close(flags: .stop)
  }
  deinit { channel.close(flags: .stop) }
}
