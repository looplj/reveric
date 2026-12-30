// Test-only bridge loaded by compose_texture_test.dart. Never linked into Runner.
import AVFoundation
import FlutterMacOS
import Metal
import VideoToolbox

private struct Failure: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

private func check(_ status: OSStatus, _ stage: String) throws {
  guard status == noErr else { throw Failure("\(stage) failed (\(status))") }
}

private let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
private let attributes: [String: Any] = [
  kCVPixelBufferPixelFormatTypeKey as String: nv12,
  kCVPixelBufferMetalCompatibilityKey as String: true,
  kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
]

// The generated fixtures are CFR without B-frames. Reject reordered samples
// instead of assuming decode order equals display order for arbitrary files.
private final class Source {
  let reader: AVAssetReader
  let output: AVAssetReaderTrackOutput
  let decoder: VTDecompressionSession

  init(_ path: String) async throws {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first,
          let format = try await track.load(.formatDescriptions).first else { throw Failure("Missing video") }
    reader = try AVAssetReader(asset: asset)
    output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    output.alwaysCopiesSampleData = false
    reader.add(output)
    var session: VTDecompressionSession?
    let spec = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true]
    try check(VTDecompressionSessionCreate(
      allocator: nil, formatDescription: format,
      decoderSpecification: spec as CFDictionary, imageBufferAttributes: attributes as CFDictionary,
      outputCallback: nil, decompressionSessionOut: &session), "Hardware decoder")
    guard let session, reader.startReading() else {
      throw reader.error ?? Failure("Reader did not start")
    }
    decoder = session
  }

  func next(_ frame: Int) throws -> CVPixelBuffer {
    // AVAssetReader also emits zero-sample edit markers, with no video format.
    var next = output.copyNextSampleBuffer()
    while next?.numSamples == 0 { next = output.copyNextSampleBuffer() }
    guard let sample = next, sample.numSamples == 1,
          CMTimeCompare(sample.presentationTimeStamp, CMTime(value: Int64(frame), timescale: 24)) == 0
    else { throw reader.error ?? Failure("Unexpected sample at frame \(frame)") }
    var decoded: CVPixelBuffer?
    var result = OSStatus(-1)
    // Both asynchronous decompression and temporal processing are disabled.
    try check(VTDecompressionSessionDecodeFrame(
      decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil
    ) { status, _, image, _, _ in
      result = status
      decoded = image
    }, "Decode")
    try check(result, "Decode callback")
    guard let decoded, CVPixelBufferGetIOSurface(decoded) != nil,
          CVPixelBufferGetPixelFormatType(decoded) == nv12,
          CVPixelBufferGetWidth(decoded) == 3840, CVPixelBufferGetHeight(decoded) == 2160
    else { throw Failure("Expected a 4K NV12 IOSurface") }
    return decoded
  }

  deinit {
    reader.cancelReading()
    VTDecompressionSessionInvalidate(decoder)
  }
}

private final class Surface: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var buffer: CVPixelBuffer?

  func publish(_ image: CVPixelBuffer) {
    lock.lock()
    buffer = image
    lock.unlock()
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return buffer.map { Unmanaged.passRetained($0) }
  }
}

// Fade two matching limited-range SDR inputs in their native Y and CbCr planes.
// The same writer-pool surface is also consumable by Flutter's texture registry.
private final class Export {
  let writer: AVAssetWriter
  let input: AVAssetWriterInput
  let adaptor: AVAssetWriterInputPixelBufferAdaptor
  let queue: MTLCommandQueue
  let pipeline: MTLComputePipelineState
  let cache: CVMetalTextureCache

  init(_ path: String) throws {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
    else { throw Failure("Metal unavailable") }
    self.queue = queue
    let library = try device.makeLibrary(source: """
      #include <metal_stdlib>
      using namespace metal;
      kernel void fade(texture2d<float, access::read> a [[texture(0)]],
                       texture2d<float, access::read> b [[texture(1)]],
                       texture2d<float, access::write> dst [[texture(2)]],
                       constant float &t [[buffer(0)]], uint2 xy [[thread_position_in_grid]]) {
        dst.write(mix(a.read(xy), b.read(xy), t), xy);
      }
      """, options: nil)
    guard let fade = library.makeFunction(name: "fade") else { throw Failure("Missing kernel") }
    pipeline = try device.makeComputePipelineState(function: fade)
    var textures: CVMetalTextureCache?
    try check(CVMetalTextureCacheCreate(nil, nil, device, nil, &textures), "Metal texture cache")
    guard let textures else { throw Failure("Missing texture cache") }
    cache = textures
    writer = try AVAssetWriter(outputURL: URL(fileURLWithPath: path), fileType: .mp4)
    input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 3840, AVVideoHeightKey: 2160,
      AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true],
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 24000000, AVVideoAllowFrameReorderingKey: false,
        AVVideoExpectedSourceFrameRateKey: 24,
      ],
    ])
    var pool = attributes
    pool[kCVPixelBufferWidthKey as String] = 3840
    pool[kCVPixelBufferHeightKey as String] = 2160
    adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: pool)
    guard writer.canAdd(input) else { throw Failure("Unsupported encoding settings") }
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? Failure("Encoder did not start") }
    writer.startSession(atSourceTime: .zero)
  }

  func append(_ a: CVPixelBuffer, _ b: CVPixelBuffer, frame: Int, progress: Float) throws -> CVPixelBuffer {
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while !input.isReadyForMoreMediaData {
      guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline else {
        throw writer.error ?? Failure("Encoder stalled")
      }
      Thread.sleep(forTimeInterval: 0.001)
    }
    guard let pool = adaptor.pixelBufferPool, let cmd = queue.makeCommandBuffer(),
          let encoder = cmd.makeComputeCommandEncoder() else { throw Failure("Missing GPU resources") }
    var pixel: CVPixelBuffer?
    try check(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel), "Writer surface")
    guard let pixel else { throw Failure("No encoder surface") }
    var refs = [CVMetalTexture]()
    encoder.setComputePipelineState(pipeline)
    var t = progress
    encoder.setBytes(&t, length: MemoryLayout<Float>.size, index: 0)
    for plane in 0...1 {
      let w = CVPixelBufferGetWidthOfPlane(pixel, plane)
      let h = CVPixelBufferGetHeightOfPlane(pixel, plane)
      for (i, buffer) in [a, b, pixel].enumerated() {
        var ref: CVMetalTexture?
        let usage: MTLTextureUsage = i == 2 ? .shaderWrite : .shaderRead
        let options = [kCVMetalTextureUsage: usage.rawValue] as CFDictionary
        try check(CVMetalTextureCacheCreateTextureFromImage(
          nil, cache, buffer, options, plane == 0 ? .r8Unorm : .rg8Unorm, w, h, plane, &ref), "Map plane")
        guard let ref, let texture = CVMetalTextureGetTexture(ref) else { throw Failure("No texture") }
        refs.append(ref)
        encoder.setTexture(texture, index: i)
      }
      encoder.dispatchThreads(MTLSize(width: w, height: h, depth: 1),
                              threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }
    encoder.endEncoding()
    cmd.commit()
    withExtendedLifetime(refs) { cmd.waitUntilCompleted() }
    guard cmd.status == .completed else { throw cmd.error ?? Failure("Metal failed") }
    guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 24))
    else { throw writer.error ?? Failure("Append failed") }
    return pixel
  }

  func finish(_ frames: Int) throws {
    writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 24))
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    guard done.wait(timeout: .now() + 15) == .success, writer.status == .completed
    else { throw writer.error ?? Failure("Writer did not complete") }
  }

  deinit {
    if writer.status == .writing { writer.cancelWriting() }
  }
}

private actor Session {
  let a: Source
  let b: Source
  let export: Export?
  var frame = 0

  init(_ paths: [String]) async throws {
    a = try await Source(paths[0])
    b = try await Source(paths[1])
    export = paths.count == 3 ? try Export(paths[2]) : nil
  }

  func publish(_ surfaces: [Surface], _ progress: Float) throws {
    try autoreleasepool {
      let left = try a.next(frame)
      let right = try b.next(frame)
      if let export {
        surfaces[0].publish(try export.append(left, right, frame: frame, progress: progress))
      } else {
        surfaces[0].publish(left)
        surfaces[1].publish(right)
      }
      frame += 1
    }
  }

  func finish() throws { try export?.finish(frame) }
}

@MainActor
private final class Probe {
  let registry: FlutterTextureRegistry
  let channel: FlutterMethodChannel
  var ids = [Int64]()
  var surfaces = [Surface]()
  var session: Session?
  var busy = false
  // The test window may be covered while measuring offline throughput.
  // Keep the same scheduling policy for the baselines and the texture runs.
  let activity = ProcessInfo.processInfo.beginActivity(
    options: .userInitiatedAllowingIdleSystemSleep, reason: "Compose texture measurement")

  init(_ registrar: FlutterPluginRegistrar) {
    registry = registrar.textures
    channel = FlutterMethodChannel(name: "test/compose_texture", binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { [self] call, result in
      Task { @MainActor in
        do {
          guard !busy else { throw Failure("Concurrent requests") }
          busy = true
          defer { busy = false }
          switch call.method {
          case "open":
            guard session == nil, let paths = call.arguments as? [String], (2...3).contains(paths.count)
            else { throw Failure("Invalid source list or session already open") }
            session = try await Session(paths)
            surfaces = (0..<(paths.count == 2 ? 2 : 1)).map { _ in Surface() }
            ids = surfaces.map { registry.register($0) }
            guard !ids.contains(0) else {
              close()
              throw Failure("Texture registration failed")
            }
            result(ids)
          case "next":
            guard let session, let progress = call.arguments as? NSNumber else { throw Failure("No session") }
            try await session.publish(surfaces, progress.floatValue)
            for id in ids { registry.textureFrameAvailable(id) }
            result(nil)
          case "finish":
            guard let session else { throw Failure("No session") }
            try await session.finish()
            result(nil)
          case "shutdown":
            close()
            ProcessInfo.processInfo.endActivity(activity)
            channel.setMethodCallHandler(nil)
            result(nil)
          case "close":
            close()
            result(nil)
          default:
            result(FlutterMethodNotImplemented)
          }
        } catch {
          result(FlutterError(code: "texture_probe", message: String(describing: error), details: nil))
        }
      }
    }
  }

  func close() {
    for id in ids where id != 0 { registry.unregisterTexture(id) }
    ids.removeAll()
    surfaces.removeAll()
    session = nil
  }
}

// The integration test loads this library into its own engine, without changing
// production plugin registration, project files or signing entitlements.
@_cdecl("installTextureProbe")
public func installTextureProbe() -> Bool {
  let install = { @MainActor in
    guard let vc = NSApp.windows.compactMap({ $0.contentViewController as? FlutterViewController }).first
    else { return false }
    _ = Probe(vc.registrar(forPlugin: "ComposeTextureProbe"))
    return true
  }
  if Thread.isMainThread { return MainActor.assumeIsolated { install() } }
  return DispatchQueue.main.sync { install() }
}
