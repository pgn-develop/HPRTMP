
import XCTest
@testable import HPRTMP

final class WindowControlTests: XCTestCase {
      
  func testAddInBytesCount() async {
    var inbytesCount: UInt64 = 0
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
  
  func testByteCountersDoNotOverflowPastUInt32Max() async {
    let windowControl = WindowControl()
    
    await windowControl.setWindowSize(1_000_000)
    await windowControl.addOutBytesCount(UInt32.max)
    await windowControl.addOutBytesCount(10)
    
    let count = await windowControl.totalOutBytesCount
    XCTAssertEqual(count, UInt64(UInt32.max) + 10)
  }
  
  func testAcknowledgementWrapAccumulatesAcrossUInt32Boundary() async {
    let windowControl = WindowControl()
    
    await windowControl.updateReceivedAcknowledgement(UInt32.max - 50)
    await windowControl.updateReceivedAcknowledgement(25)
    
    let ack = await windowControl.receivedAcknowledgement
    XCTAssertEqual(ack, UInt64(UInt32.max) + 26)
  }

  func testPriorityQueueFlushRemovesAudioAndVideoMessages() async {
    let queue = PriorityQueue()

    await queue.enqueue(ChunkSizeMessage(size: 512), firstType: true)
    await queue.enqueue(AudioMessage(msgStreamId: 1, data: Data([0xAF, 0x01]), timestamp: 10), firstType: false)
    await queue.enqueue(VideoMessage(msgStreamId: 1, data: Data([0x17, 0x01]), timestamp: 10), firstType: false)
    await queue.enqueue(AudioMessage(msgStreamId: 1, data: Data([0xAF, 0x01, 0x00]), timestamp: 20), firstType: false)

    await queue.flush()

    let pendingMessageCount = await queue.pendingMessageCount
    let firstMessage = await queue.dequeue()?.message
    let isEmpty = await queue.isEmpty

    XCTAssertEqual(pendingMessageCount, 1)
    XCTAssertTrue(firstMessage is ChunkSizeMessage)
    XCTAssertTrue(isEmpty)
  }
}
