import Foundation
import os

actor MessageDecoder {
  private struct ChunkStreamContext {
    let messageLength: Int
    let messageType: MessageType
    let messageStreamId: Int
    let timestamp: UInt32
    let timestampDelta: UInt32
  }

  private var data = Data()
  
  private let chunkDecoder = ChunkDecoder()
  
  private var maxChunkSize: Int = Int(128)
  
  private(set) var isDecoding = false
  
  private let logger = Logger(subsystem: "HPRTMP", category: "MessageDecoder")
  
  private var chunkStreamContexts: [UInt16: ChunkStreamContext] = [:]
  
  func setMaxChunkSize(maxChunkSize: Int) async {
    self.maxChunkSize = maxChunkSize
    await chunkDecoder.setMaxChunkSize(maxChunkSize: maxChunkSize)
  }
  
  func append(_ newData: Data) {
    self.data.append(newData)
  }
  
  var remainDataCount: Int {
    data.count
  }
  
  func decode() async -> (RTMPMessage?, Int) {
    guard !isDecoding else { return (nil, 0) }
    logger.debug("decode message start")
    isDecoding = true
    defer {
      isDecoding = false
    }

    let (message,size) = await decodeMessage(data: data)
    guard size > 0 else { return (nil, 0) }
    data.removeFirst(size)
    logger.debug("MessageDecoder remain data count: \(self.data.count)")
    return (message, size)
  }
  
  func reset() async {
    data = Data()
    isDecoding = false
    chunkStreamContexts.removeAll()
    await chunkDecoder.reset()
  }
  
  func createMessage(chunkStreamId: UInt16, msgStreamId: Int, messageType: MessageType, timestamp: UInt32, chunkPayload: Data) -> RTMPMessage? {
    switch messageType {
    case .chunkSize:
      let size = Data(chunkPayload.reversed()).uint32
      return ChunkSizeMessage(size: size)
    case .control:
      return ControlMessage(type: messageType)
    case .peerBandwidth:
      guard let windowAckSize = chunkPayload[safe: 0..<4]?.reversed() else {
        return nil
      }
      let peer = Data(windowAckSize).uint32
      return PeerBandwidthMessage(windowSize: peer, limit: .dynamic)
    case .command(type: let type):
      let data = type == .amf0 ? chunkPayload.decodeAMF0() : chunkPayload.decodeAMF3()
      
      // first is command name
      guard let commandName = data?.first as? String else { return nil }
      
      // second is Transaction ID, number
      let transactionId = data?[safe: 1] as? Double
      
      // third is command object
      let objcet = data?[safe: 2] as? [String: Any]
      
      // fourth is info, maybe object([String: Any?]) or Number(connect messsage)
      let info = data?[safe: 3]
      
      return CommandMessage(encodeType: type, commandName: commandName, msgStreamId: msgStreamId, transactionId: Int(transactionId ?? 0), commandObject: objcet, info: info)
    case .data(type: let type):
      return DataMessage(encodeType: type, msgStreamId: msgStreamId)
    case .share(type: let type):
      let data = type == .amf0 ? chunkPayload.decodeAMF0() : chunkPayload.decodeAMF3()
      let sharedObjectName = data?.first as? String
      let sharedObject = data?[safe: 1] as? [String: Any]
      return SharedObjectMessage(encodeType: type, msgStreamId: msgStreamId, sharedObjectName: sharedObjectName, sharedObject: sharedObject)
    case .audio:
      return AudioMessage(msgStreamId: msgStreamId, data: chunkPayload, timestamp: timestamp)
    case .video:
      return VideoMessage(msgStreamId: msgStreamId, data: chunkPayload, timestamp: timestamp)
    case .aggreate:
      return nil
    case .abort:
      return AbortMessage(chunkStreamId: chunkStreamId)
    case .acknowledgement:
      let size = Data(chunkPayload.reversed()).uint32
      return AcknowledgementMessage(sequence: size)
    case .windowAcknowledgement:
      guard let windowAckSize = chunkPayload[safe: 0..<4]?.reversed() else {
        return nil
      }
      let size = Data(windowAckSize).uint32
      return WindowAckMessage(size: size)
    case .none:
      return nil
    }
  }
  
  func decodeMessage(data: Data) async -> (RTMPMessage?,Int) {
    let (firstChunk, chunkSize) = await chunkDecoder.decodeChunk(data: data)
    guard let firstChunk = firstChunk else {
      return (nil,0)
    }
    
    let streamId = firstChunk.chunkHeader.basicHeader.streamId
    guard let context = buildContext(streamId: streamId, messageHeader: firstChunk.chunkHeader.messageHeader) else {
      return (nil, 0)
    }
    chunkStreamContexts[streamId] = context
    
    return await buildMessage(firstChunk: firstChunk, chunkSize: chunkSize, data: data, context: context)
  }
  
  private func buildContext(streamId: UInt16, messageHeader: MessageHeader) -> ChunkStreamContext? {
    switch messageHeader {
    case let messageHeaderType0 as MessageHeaderType0:
      return ChunkStreamContext(messageLength: messageHeaderType0.messageLength,
                                messageType: messageHeaderType0.type,
                                messageStreamId: messageHeaderType0.messageStreamId,
                                timestamp: messageHeaderType0.timestamp,
                                timestampDelta: 0)
    case let messageHeaderType1 as MessageHeaderType1:
      guard let previousContext = chunkStreamContexts[streamId] else { return nil }
      return ChunkStreamContext(messageLength: messageHeaderType1.messageLength,
                                messageType: messageHeaderType1.type,
                                messageStreamId: previousContext.messageStreamId,
                                timestamp: previousContext.timestamp &+ messageHeaderType1.timestampDelta,
                                timestampDelta: messageHeaderType1.timestampDelta)
    case let messageHeaderType2 as MessageHeaderType2:
      guard let previousContext = chunkStreamContexts[streamId] else { return nil }
      return ChunkStreamContext(messageLength: previousContext.messageLength,
                                messageType: previousContext.messageType,
                                messageStreamId: previousContext.messageStreamId,
                                timestamp: previousContext.timestamp &+ messageHeaderType2.timestampDelta,
                                timestampDelta: messageHeaderType2.timestampDelta)
    case is MessageHeaderType3:
      guard let previousContext = chunkStreamContexts[streamId] else { return nil }
      return ChunkStreamContext(messageLength: previousContext.messageLength,
                                messageType: previousContext.messageType,
                                messageStreamId: previousContext.messageStreamId,
                                timestamp: previousContext.timestamp &+ previousContext.timestampDelta,
                                timestampDelta: previousContext.timestampDelta)
    default:
      return nil
    }
  }
  
  private func buildMessage(firstChunk: Chunk, chunkSize: Int, data: Data, context: ChunkStreamContext) async -> (RTMPMessage?, Int) {
    if context.messageLength <= maxChunkSize {
      let message = createMessage(chunkStreamId: firstChunk.chunkHeader.basicHeader.streamId,
                                  msgStreamId: context.messageStreamId,
                                  messageType: context.messageType,
                                  timestamp: context.timestamp,
                                  chunkPayload: firstChunk.chunkData)
      return (message, chunkSize)
    }
    
    var remainPayloadSize = context.messageLength - firstChunk.chunkData.count
    var totalPayload = firstChunk.chunkData
    var allChunkSize = chunkSize
    while remainPayloadSize > 0 {
      let (chunk, nextChunkSize) = await chunkDecoder.decodeChunk(data: data.advanced(by: allChunkSize))
      guard let chunk else { return (nil, 0) }
      guard chunk.chunkHeader.basicHeader.streamId == firstChunk.chunkHeader.basicHeader.streamId else {
        return (nil, 0)
      }
      totalPayload.append(chunk.chunkData)
      allChunkSize += nextChunkSize
      remainPayloadSize -= chunk.chunkData.count
    }
    
    let message = createMessage(chunkStreamId: firstChunk.chunkHeader.basicHeader.streamId,
                                msgStreamId: context.messageStreamId,
                                messageType: context.messageType,
                                timestamp: context.timestamp,
                                chunkPayload: totalPayload)
    return (message, allChunkSize)
  }
}
