///|
test "repair feedback counts distinct ESIs and skips accepted repairs" {
  let source = Array::makei(10, i => Bytes::from_array([i.to_byte()]))
  let tx = @moon-raptorq.StandardBlockEncoder::new(source).unwrap()
  let rx = @moon-raptorq.StandardBlockDecoder::new(10, 1).unwrap()
  for i in 0..<7 {
    let bytes = tx.symbol(i).unwrap()
    assert_true(rx.push(i, bytes).unwrap())
    assert_false(rx.push(i, bytes).unwrap())
  }
  let repair = tx.symbol(11).unwrap()
  assert_true(rx.push(11, repair).unwrap())
  assert_eq(rx.received(), 8)
  assert_true(rx.decode().unwrap() is None)
  let ids = rx.request_repairs(2).unwrap()
  assert_eq(ids, [10, 12, 13, 14])
  for id in ids {
    assert_true(rx.push(id, tx.symbol(id).unwrap()).unwrap())
  }
  assert_eq(rx.received(), 12)
  assert_eq(rx.decode().unwrap().unwrap(), source)
  assert_eq(rx.request_repairs(2).unwrap(), [15])
  assert_true(rx.request_repairs(-1) is Err(_))
  assert_true(rx.request_repairs(4097) is Err(_))
}

///|
test "rank checked feedback confirms recoverability before transmission" {
  let source = Array::makei(10, i => Bytes::make(3, i.to_byte()))
  let tx = @moon-raptorq.StandardBlockEncoder::new(source).unwrap()
  let rx = @moon-raptorq.StandardBlockDecoder::new(10, 3).unwrap()
  for id in [0, 2, 4, 6, 8, 10] {
    ignore(rx.push(id, tx.symbol(id).unwrap()).unwrap())
  }
  assert_true(rx.rank_checked_repairs(-1) is Err(_))
  assert_true(rx.rank_checked_repairs(3).unwrap() is None)
  let extra = rx.rank_checked_repairs(12).unwrap().unwrap()
  assert_eq(rx.received(), 6)
  assert_eq(extra[0], 11)
  for id in extra {
    assert_true(rx.push(id, tx.symbol(id).unwrap()).unwrap())
  }
  assert_eq(rx.rank_checked_repairs(0).unwrap().unwrap().length(), 0)
  assert_eq(rx.decode().unwrap().unwrap(), source)
}
