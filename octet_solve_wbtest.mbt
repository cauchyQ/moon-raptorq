///|
test "single-octet solver matches a lane of the independent stripe solver" {
  for k in [1, 10, 11, 18, 63, 257, 511] {
    let symbols = Array::makei(k, i => {
      Bytes::from_array([((i * 157 + 89) % 256).to_byte()])
    })
    let one = StandardBlockEncoder::new(symbols).unwrap()
    let two = StandardBlockEncoder::new(
      symbols.map(x => Bytes::from_array([x[0], 0x77])),
    ).unwrap()
    let receiver = StandardBlockDecoder::new(k, 1).unwrap()
    for id in [0, k - 1, k, k + 100, 16777215] {
      assert_eq(one.symbol(id).unwrap()[0], two.symbol(id).unwrap()[0])
    }
    for i in 0..<(k + 8) {
      let id = 16777215 - i * 227
      let symbol = Bytes::from_array([two.symbol(id).unwrap()[0]])
      assert_true(receiver.push(id, symbol).unwrap())
      assert_false(receiver.push(id, symbol).unwrap())
      if i == k - 2 {
        assert_eq(receiver.decode().unwrap(), None)
      }
    }
    assert_eq(receiver.decode().unwrap(), Some(symbols))
  }
}

///|
test "single-octet recovery rejects inconsistent extra repair symbols" {
  let symbols = [b"a", b"b", b"c"]
  let encoder = StandardBlockEncoder::new(symbols).unwrap()
  let receiver = StandardBlockDecoder::new(3, 1).unwrap()
  for i, bytes in symbols {
    receiver.push(i, bytes).unwrap() |> ignore
  }
  let actual = encoder.symbol(3).unwrap()[0].to_int()
  receiver.push(3, Bytes::from_array([(actual ^ 1).to_byte()])).unwrap()
  |> ignore
  assert_true(receiver.decode() is Err(InconsistentEquations))
}
