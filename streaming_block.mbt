///|
/// Transcode any full-rank ESI set to selected source or repair symbols.
/// read(esi, offset, length) must supply exactly length bytes.
/// write(esi, offset, bytes) receives provisional output. Commit only on Ok(true).
/// Ok(false) means that additional independent input symbols are needed.
pub fn transcode_stripes(
  k : Int32,
  size : Int32,
  received : Array[Int32],
  requested : Array[Int32],
  read : (Int32, Int32, Int32) -> Result[Bytes, RaptorError],
  write : (Int32, Int32, Bytes) -> Result[Unit, RaptorError],
  limits~ : ExecutionLimits = ExecutionLimits::defaults(),
) -> Result[Bool, RaptorError] {
  match StripePlan::new(k, size, received, requested, limits~) {
    Err(e) => Err(e)
    Ok(None) => Ok(false)
    Ok(Some(plan)) =>
      match plan.run(0, size, read, write) {
        Err(e) => Err(e)
        Ok(_) => Ok(true)
      }
  }
}

///|
/// Reusable elimination schedule for one block layout. No payload is retained.
struct StripePlan {
  k : Int32
  size : Int32
  width : Int32
  ids : Array[Int32]
  targets : Array[Int32]
  tape : RowTape
}

///|
/// Snapshot both ESI lists. None denotes insufficient rank before any I/O.
pub fn StripePlan::new(
  k : Int32,
  size : Int32,
  received : Array[Int32],
  requested : Array[Int32],
  limits~ : ExecutionLimits = ExecutionLimits::defaults(),
) -> Result[StripePlan?, RaptorError] {
  match validate_standard_symbols(k, size, limits) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if received.length() > k + 4096 {
    return Err(ResourceLimit("retained symbol budget K+4096"))
  }
  if requested.length() > 16777216 {
    return Err(InvalidPacket("too many target ESIs"))
  }
  let ids = received.copy()
  let targets = requested.copy()
  for list in [ids, targets] {
    let seen : Map[Int32, Bool] = Map([])
    for id in list {
      if id < 0 || id >= 16777216 || seen.contains(id) {
        return Err(InvalidPacket("invalid or repeated ESI"))
      }
      seen[id] = true
    }
  }
  if ids.length() < k {
    return Ok(None)
  }
  let p = parameters(k)
  let pad = p.extended - k
  let prefix = p.ldpc + p.hdpc + pad
  let width = (limits.symbol_elements / (prefix + ids.length()).to_int64())
    .to_int()
    .min(size)
  if width < 1 {
    return Err(ResourceLimit("cannot allocate one payload stripe"))
  }
  let rows = sparse_constraints(p)
  for id in k..<p.extended {
    rows.push(sparse_equation(p, id))
  }
  for id in ids {
    rows.push(sparse_equation(p, if id < k { id } else { id + pad }))
  }
  let tape = match compile_rows(rows, p, limits) {
    Err(e) => return Err(e)
    Ok(None) => return Ok(None)
    Ok(Some(t)) => t
  }
  Ok(Some({ k, size, width, ids, targets, tape, }))
}

///|
/// Process [start,end) within every symbol, using absolute byte offsets.
/// Retry only with the same immutable input. Discard provisional writes on error.
pub fn StripePlan::run(
  self : StripePlan,
  start : Int32,
  end : Int32,
  read : (Int32, Int32, Int32) -> Result[Bytes, RaptorError],
  write : (Int32, Int32, Bytes) -> Result[Unit, RaptorError],
) -> Result[Unit, RaptorError] {
  if start < 0 || end < start || end > self.size {
    return Err(InvalidParameters("stripe range outside symbol"))
  }
  let k = self.k
  let p = parameters(k)
  let pad = p.extended - k
  let prefix = p.ldpc + p.hdpc + pad
  let mut offset = start
  while offset < end {
    let span = self.width.min(end - offset)
    let data = zero_matrix(prefix, span)
    for id in self.ids {
      let bytes = match read(id, offset, span) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      if bytes.length() != span {
        return Err(InvalidPacket("wrong input stripe length"))
      }
      data.push(payload_row(bytes))
    }
    let values = match self.tape.apply_rows(data) {
      Err(e) => return Err(e)
      Ok(v) => v
    }
    for id in self.targets {
      let payload = encoded_payload(
        p,
        values,
        if id < k {
          id
        } else {
          id + pad
        },
        span,
      )
      match write(id, offset, payload) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    }
    offset += span
  }
  Ok(())
}

///|
test "stripe callbacks emit repair and recover missing bytes" {
  let src = [b"abcdefghi", b"123456789", b"987654321"]
  let enc = StandardBlockEncoder::new(src).unwrap()
  let limits = ExecutionLimits::new(symbol_elements=80L).unwrap()
  let emitted = Map([
    (1, @buffer.Buffer::Buffer()),
    (23, @buffer.Buffer::Buffer()),
  ])
  let ok = transcode_stripes(
    3,
    9,
    [0, 2, 3, 4, 5, 6],
    [1, 23],
    (id, off, n) => {
      let packet = enc.symbol(id).unwrap()
      Ok(packet[off:off + n].to_owned())
    },
    (id, _, bytes) => {
      emitted[id].write_bytesview(bytes[:])
      Ok(())
    },
    limits~,
  ).unwrap()
  assert_true(ok)
  assert_eq(emitted[1].to_bytes(), src[1])
  assert_eq(emitted[23].to_bytes(), enc.symbol(23).unwrap())
}

///|
test "reusable stripe plan survives failures, input list edits and out-of-order ranges" {
  let src = [b"abcdefghi", b"123456789", b"987654321"]
  let enc = StandardBlockEncoder::new(src).unwrap()
  let ids = [0, 2, 3, 4, 5, 6]
  let targets = [1]
  let plan = StripePlan::new(
      3,
      9,
      ids,
      targets,
      limits=ExecutionLimits::new(symbol_elements=80L).unwrap(),
    )
    .unwrap()
    .unwrap()
  ids[0] = 1
  targets[0] = 0
  let output = Array::make(9, b'0')
  let read = (id, off, n) => Ok(enc.symbol(id).unwrap()[off:off + n].to_owned())
  let write = (id, off, bytes : Bytes) => {
    if id != 1 {
      abort("target list changed")
    }
    for i in 0..<bytes.length() {
      output[off + i] = bytes[i]
    }
    Ok(())
  }
  assert_true(plan.run(-1, 1, read, write) is Err(_))
  assert_true(plan.run(8, 10, read, write) is Err(_))
  assert_true(plan.run(7, 6, read, write) is Err(_))
  assert_true(plan.run(0, 9, (_, _, _) => Ok(b""), write) is Err(_))
  assert_true(
    plan.run(0, 9, read, (_, _, _) => Err(InvalidPacket("sink"))) is Err(_),
  )
  plan.run(9, 9, read, write).unwrap()
  plan.run(4, 9, read, write).unwrap()
  plan.run(0, 4, read, write).unwrap()
  assert_eq(Bytes::from_array(output[:]), src[1])
}
