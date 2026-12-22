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
  match validate_standard_symbols(k, size, limits) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let ids = received.copy()
  let targets = requested.copy()
  if ids.length() > k + 4096 {
    return Err(ResourceLimit("retained symbol budget K+4096"))
  }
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
    return Ok(false)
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
    Ok(None) => return Ok(false)
    Ok(Some(t)) => t
  }
  let mut offset = 0
  while offset < size {
    let span = width.min(size - offset)
    let data = zero_matrix(prefix, span)
    for id in ids {
      let bytes = match read(id, offset, span) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      if bytes.length() != span {
        return Err(InvalidPacket("wrong input stripe length"))
      }
      data.push(payload_row(bytes))
    }
    let values = match tape.apply_rows(data) {
      Err(e) => return Err(e)
      Ok(v) => v
    }
    for id in targets {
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
  Ok(true)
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
