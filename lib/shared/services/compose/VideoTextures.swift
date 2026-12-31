// Shared iOS/macOS source for Compose. Only metadata and texture ids cross the channel.
import AVFoundation
import VideoToolbox
import CoreImage
import Metal
#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

private struct TextureFailure: Error, CustomStringConvertible {
  let description: String
  let unsupported: Bool
  init(_ message: String, unsupported: Bool = false) {
    description = message
    self.unsupported = unsupported
  }

  static func code(for error: Error) -> String {
    if (error as? TextureFailure)?.unsupported == true { return "video_texture_unsupported" }
    if let avError = error as? AVError {
      switch avError.code {
      case .decoderNotFound, .formatUnsupported:
        return "video_texture_unsupported"
      case .decoderTemporarilyUnavailable:
        return "video_texture_busy"
      default: break
      }
    }
    return "video_texture"
  }
}

private final class VideoSurface: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var buffer: CVPixelBuffer?

  func publish(_ pixel: CVPixelBuffer) {
    lock.lock()
    buffer = pixel
    lock.unlock()
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return buffer.map { Unmanaged.passRetained($0) }
  }
}

// AVAssetReader drives VideoToolbox and emits samples in presentation order,
// including B-frames and edit lists. One reader per active source, off the UI thread.
private actor VideoReader {
  let asset: AVURLAsset
  let track: AVAssetTrack
  let fps: Double
  let width: Int
  let height: Int
  let matrix: CFString
  let pixelFormat: OSType
  let vfr: Bool
  var pool: CVPixelBufferPool?
  var poolWidth = 0
  var poolHeight = 0
  var pending: CMSampleBuffer?
  var current: CMSampleBuffer?
  static let context = MTLCreateSystemDefaultDevice().map {
    CIContext(mtlDevice: $0, options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
  }
  var reader: AVAssetReader?
  var output: AVAssetReaderTrackOutput?
  var positionUs = -1

  init(path: String, fps: Double, width: Int, height: Int, bt709: Bool, fullRange: Bool,
       tenBit: Bool, vfr: Bool) async throws {
    self.fps = fps
    self.vfr = vfr
    self.width = width
    self.height = height
    // Match the FFmpeg source matrix even for untagged HD video. AVFoundation
    // infers BT.709 from dimensions, while the existing decoder defaults to 601.
    matrix = bt709 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4
    if tenBit {
      pixelFormat = fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                              : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    } else {
      pixelFormat = fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                              : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    }
    let file = AVURLAsset(url: URL(fileURLWithPath: path))
    let tracks = try await file.loadTracks(withMediaType: .video)
    guard tracks.count == 1, let video = tracks.first,
          let desc = try await video.load(.formatDescriptions).first,
          VTIsHardwareDecodeSupported(CMFormatDescriptionGetMediaSubType(desc)) else {
      throw TextureFailure("Unsupported hardware video track", unsupported: true)
    }
    asset = file
    track = video
  }

  private func surfacePool(_ width: Int, _ height: Int) throws -> CVPixelBufferPool {
    if poolWidth == width, poolHeight == height, let pool { return pool }
    var buffers: CVPixelBufferPool?
    let attributes: [String: Any] = [
      kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &buffers) == kCVReturnSuccess,
          let buffers else { throw TextureFailure("Cannot allocate surface pool") }
    pool = buffers
    poolWidth = width
    poolHeight = height
    return buffers
  }

  // Measure wall time on the reader actor without adding GPU fences. Core Image
  // evaluates conversion and Lanczos together, so report scaled renders separately.
  private var seekNs: UInt64 = 0, sampleNs: UInt64 = 0, setupNs: UInt64 = 0
  private var renderNs: UInt64 = 0, scaleRenderNs: UInt64 = 0
  private var seeks: Int64 = 0, samples: Int64 = 0, frames: Int64 = 0, scaledFrames: Int64 = 0

  func timings() -> [String: Int64] {
    [
      "nativeSeekUs": Int64(seekNs / 1000), "nativeSeekCount": seeks,
      "nativeSampleUs": Int64(sampleNs / 1000), "nativeSampleCount": samples,
      "nativeSetupUs": Int64(setupNs / 1000), "nativeRenderUs": Int64(renderNs / 1000),
      "nativeScaleRenderUs": Int64(scaleRenderNs / 1000),
      "nativeScaledFrames": scaledFrames, "nativeFrames": frames,
    ]
  }

  private func nextSample() -> CMSampleBuffer? {
    let start = DispatchTime.now().uptimeNanoseconds
    let sample = output?.copyNextSampleBuffer()
    sampleNs += DispatchTime.now().uptimeNanoseconds - start
    samples += 1
    return sample
  }

  private func seek(_ timeUs: Int) throws {
    let start = DispatchTime.now().uptimeNanoseconds
    defer {
      seekNs += DispatchTime.now().uptimeNanoseconds - start
      seeks += 1
    }
    reader?.cancelReading()
    pending = nil
    current = nil
    let next = try AVAssetReader(asset: asset)
    let stream = AVAssetReaderTrackOutput(track: track, outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ])
    stream.alwaysCopiesSampleData = false
    guard next.canAdd(stream) else { throw TextureFailure("Unsupported video output", unsupported: true) }
    next.add(stream)
    if timeUs > 0 {
      // AVAssetReader clips the first PTS to the range start. Keep that partial sample outside the target half-frame.
      let start = CMTime(seconds: max(0, Double(timeUs) / 1_000_000 - 0.75 / fps),
                         preferredTimescale: 1_000_000)
      next.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
    }
    guard next.startReading() else { throw next.error ?? TextureFailure("Reader did not start") }
    reader = next
    output = stream
  }

  // VFR samples stay visible from their own presentation timestamp until the next one.
  // Keep one sample ahead, including across requests within the same frame interval.
  private func select(_ frame: Int, _ timeUs: Int) throws -> CMSampleBuffer {
    if output == nil || timeUs <= positionUs || Double(timeUs - positionUs) * fps > 12_000_000 {
      try seek(timeUs)
    }
    while let sample = pending ?? nextSample() {
      pending = nil
      if sample.numSamples == 0 { continue }
      let pts = sample.presentationTimeStamp.seconds
      guard pts.isFinite else { throw TextureFailure("Missing sample timestamp") }
      if vfr {
        if (pts * 1_000_000).rounded() > Double(timeUs) {
          pending = sample
          break
        }
        current = sample
        continue
      }
      if pts * fps < Double(frame) - 0.5 { continue }
      guard abs(pts * fps - Double(frame)) < 0.1 else {
        throw TextureFailure("Unexpected timestamp at frame \(frame), pts=\(pts)")
      }
      return sample
    }
    if let error = reader?.error { throw error }
    guard vfr, let current else { throw TextureFailure("Missing video frame \(frame)") }
    return current
  }

  func read(_ frame: Int, timeUs: Int, targetWidth: Int, targetHeight: Int, into surface: VideoSurface) throws {
    try autoreleasepool {
      guard targetWidth > 0, targetHeight > 0, targetWidth <= width, targetHeight <= height else {
        throw TextureFailure("Invalid texture dimensions")
      }
      let sample = try select(frame, timeUs)
      guard let pixel = sample.imageBuffer, CVPixelBufferGetIOSurface(pixel) != nil,
            CVPixelBufferGetPixelFormatType(pixel) == pixelFormat,
            CVPixelBufferGetWidth(pixel) == width, CVPixelBufferGetHeight(pixel) == height
      else { throw TextureFailure("Incompatible surface at frame \(frame), expected \(width)x\(height) format=\(pixelFormat)") }
      let setupStart = DispatchTime.now().uptimeNanoseconds
      var rgb: CVPixelBuffer?
      let pool = try surfacePool(targetWidth, targetHeight)
      guard let context = Self.context,
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &rgb) == kCVReturnSuccess, let rgb
      else { throw TextureFailure("Cannot allocate Metal surface") }
      let renderStart = DispatchTime.now().uptimeNanoseconds
      setupNs += renderStart - setupStart
      CVBufferSetAttachment(pixel, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
      var image = CIImage(cvPixelBuffer: pixel, options: [.colorSpace: NSNull()])
      // Filter on Metal before allocating the Flutter snapshot. Clamp edges so Lanczos
      // does not sample transparent pixels at the edge of a full-bleed shot.
      let scaled = targetWidth != width || targetHeight != height
      if scaled {
        let scaleX = Double(targetWidth) / Double(width)
        let scaleY = Double(targetHeight) / Double(height)
        image = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
          kCIInputScaleKey: scaleY, kCIInputAspectRatioKey: scaleX / scaleY,
        ])
      }
      context.render(image, to: rgb, bounds: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight),
                     colorSpace: nil)
      let elapsed = DispatchTime.now().uptimeNanoseconds - renderStart
      if scaled {
        scaleRenderNs += elapsed
        scaledFrames += 1
      } else {
        renderNs += elapsed
      }
      frames += 1
      surface.publish(rgb)
      positionUs = timeUs
    }
  }

  deinit { reader?.cancelReading() }
}

@MainActor
final class ComposeVideoTextures {
  private let registry: FlutterTextureRegistry
  private var sessions = [Int64: (VideoReader, VideoSurface)]()
  #if os(macOS)
  private var activity: NSObjectProtocol?
  private var exports = 0

  // The last texture closes before audio muxing and full-file validation.
  // Keep both stages active while the window is hidden, without inhibiting sleep.
  private func updateActivity() {
    if sessions.isEmpty && exports == 0 {
      if let activity {
        ProcessInfo.processInfo.endActivity(activity)
        self.activity = nil
      }
    } else if activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Compose video rendering")
    }
  }
  #endif

  init(_ registrar: FlutterPluginRegistrar) {
    #if os(macOS)
    registry = registrar.textures
    let messenger = registrar.messenger
    #else
    registry = registrar.textures()
    let messenger = registrar.messenger()
    #endif
    let channel = FlutterMethodChannel(name: "reveric/compose_textures", binaryMessenger: messenger)
    channel.setMethodCallHandler { [self] call, result in
      Task { @MainActor in
        do {
          #if os(macOS)
          if call.method == "beginExport" || call.method == "endExport" {
            if call.method == "beginExport" {
              exports += 1
            } else {
              guard exports > 0 else { throw TextureFailure("Unbalanced export activity") }
              exports -= 1
            }
            updateActivity()
            result(nil)
            return
          }
          #endif
          guard let args = call.arguments as? [String: Any] else {
            throw TextureFailure("Missing texture arguments")
          }
          if call.method == "open", let path = args["path"] as? String,
             let fps = args["fps"] as? Double, fps > 0,
             let width = args["width"] as? Int, let height = args["height"] as? Int,
             let bt709 = args["bt709"] as? Bool, let fullRange = args["fullRange"] as? Bool,
             let rotation = args["rotation"] as? Int, rotation % 90 == 0,
             let tenBit = args["tenBit"] as? Bool, let vfr = args["vfr"] as? Bool {
            let swap = rotation % 180 != 0
            let reader = try await VideoReader(path: path, fps: fps, width: swap ? height : width,
                                               height: swap ? width : height, bt709: bt709,
                                               fullRange: fullRange, tenBit: tenBit, vfr: vfr)
            let surface = VideoSurface()
            let id = registry.register(surface)
            #if os(macOS)
            guard id > 0 else { throw TextureFailure("Texture registration failed") }
            #else
            guard id >= 0 else { throw TextureFailure("Texture registration failed") }
            #endif
            sessions[id] = (reader, surface)
            #if os(macOS)
            updateActivity()
            #endif
            result(id)
          } else if let id = args["id"] as? Int64, let (reader, surface) = sessions[id] {
            if call.method == "read", let frame = args["frame"] as? Int, frame >= 0,
               let timeUs = args["timeUs"] as? Int, timeUs >= 0,
               let width = args["targetWidth"] as? Int, let height = args["targetHeight"] as? Int {
              try await reader.read(frame, timeUs: timeUs, targetWidth: width, targetHeight: height, into: surface)
              guard sessions[id]?.1 === surface else { throw TextureFailure("Session closed") }
              registry.textureFrameAvailable(id)
              result(nil)
            } else if call.method == "close" {
              sessions.removeValue(forKey: id)
              registry.unregisterTexture(id)
              #if os(macOS)
              updateActivity()
              #endif
              if args["timings"] as? Bool == true {
                result(await reader.timings())
              } else {
                result(nil)
              }
            } else {
              result(FlutterMethodNotImplemented)
            }
          } else {
            throw TextureFailure("Invalid session or source arguments")
          }
        } catch {
          let diagnostic = (error as? TextureFailure)?.description ??
            "\((error as NSError).domain) \((error as NSError).code)"
          result(FlutterError(code: TextureFailure.code(for: error), message: "\(call.method): \(diagnostic)", details: nil))
        }
      }
    }
  }
}
