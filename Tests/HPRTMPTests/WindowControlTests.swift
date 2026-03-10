
import XCTest
@testable import HPRTMP

final class WindowControlTests: XCTestCase {
      
  func testAddInBytesCount() async {
    var inbytesCount: UInt32 = 0
    let windowControl = WindowControl()
    
    await windowControl.setWindowSize(250000)
    await windowControl.setInBytesWindowEvent { totalInBytes in
      inbytesCount = totalInBytes
    }
        
    await windowControl.addInBytesCount(250000)
    
    let count = await windowControl.totalInBytesCount
    let seq = await windowControl.totalInBytesSeq
    XCTAssertEqual(count, 250000)
    XCTAssertEqual(seq, 2)
    XCTAssertEqual(inbytesCount, 250000)

    
    await windowControl.addInBytesCount(250000)
    let count2 = await windowControl.totalInBytesCount
    let seq2 = await windowControl.totalInBytesSeq
    XCTAssertEqual(count2, 500000)
    XCTAssertEqual(seq2, 3)
    XCTAssertEqual(inbytesCount, 500000)
  }
  
  func testAddOutBytesCount() async {
    let windowControl = WindowControl()
    await windowControl.setWindowSize(250000)

    await windowControl.addOutBytesCount(250000)
    
    let count = await windowControl.totalOutBytesCount
    let seq = await windowControl.totalOutBytesSeq
    XCTAssertEqual(count, 250000)
    XCTAssertEqual(seq, 2)

    
    await windowControl.addOutBytesCount(250000)
    let count2 = await windowControl.totalOutBytesCount
    let seq2 = await windowControl.totalOutBytesSeq
    XCTAssertEqual(count2, 500000)
    XCTAssertEqual(seq2, 3)
  }
  
  func testShouldWaitAcknowledgement() async {
    let windowControl = WindowControl()

    await windowControl.setWindowSize(240000)
    
    for _ in 0..<5 {
      await windowControl.addOutBytesCount(50000)
    }
    var shouldWaitAcknowledgement = await windowControl.shouldWaitAcknowledgement
    XCTAssertTrue(shouldWaitAcknowledgement)
    
    await windowControl.updateReceivedAcknowledgement(250000)
    shouldWaitAcknowledgement = await windowControl.shouldWaitAcknowledgement
    XCTAssertFalse(shouldWaitAcknowledgement)
  }

  func testPriorityQueueFlushAudioRemovesOnlyAudioMessages() async {
    let queue = PriorityQueue()

    await queue.enqueue(ChunkSizeMessage(size: 512), firstType: true)
    await queue.enqueue(AudioMessage(msgStreamId: 1, data: Data([0xAF, 0x01]), timestamp: 10), firstType: false)
    await queue.enqueue(VideoMessage(msgStreamId: 1, data: Data([0x17, 0x01]), timestamp: 10), firstType: false)
    await queue.enqueue(AudioMessage(msgStreamId: 1, data: Data([0xAF, 0x01, 0x00]), timestamp: 20), firstType: false)

    await queue.flushAudio()

    let pendingMessageCount = await queue.pendingMessageCount
    let firstMessage = await queue.dequeue()?.message
    let secondMessage = await queue.dequeue()?.message

    XCTAssertEqual(pendingMessageCount, 2)
    XCTAssertTrue(firstMessage is ChunkSizeMessage)
    XCTAssertTrue(secondMessage is VideoMessage)
  }
}
