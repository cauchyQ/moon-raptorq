///|
/// An operation uses two integers. A self-reference denotes multiplication.
/// All row ids fit in 24 bits (Kmax plus constraints and retained repairs).
priv struct RowTape {
  ops : Array[Int32]
  outputs : Array[Int32]
  checks : Array[Int32]
}

///|
fn RowTape::record_op(
  self : RowTape,
  dst : Int32,
  src : Int32,
  factor : Int32,
) -> Unit {
  if dst == src && factor == 1 {
    return
  }
  self.ops.push(dst)
  self.ops.push((src << 8) | factor)
}

///|
fn stripe_solve(
  rows : Array[Map[Int32, Int32]],
  inputs : Array[Bytes],
  p : Parameters,
  size : Int32,
  limits : ExecutionLimits,
  decoder : StandardBlockDecoder?,
) -> Result[Array[Bytes]?, RaptorError] {
  let width = (limits.symbol_elements / inputs.length().to_int64())
    .to_int()
    .min(size)
  if width < 1 {
    return Err(ResourceLimit("cannot allocate one payload stripe"))
  }
  let tape = match compile_rows(rows, p, limits) {
    Err(e) => return Err(e)
    Ok(None) => return Ok(None)
    Ok(Some(t)) => t
  }
  let n = match decoder {
    None => p.total
    Some(d) => d.k
  }
  let result = Array::make(n, b"")
  let pending : Array[Int32] = []
  let buffers : Array[@buffer.Buffer] = []
  for id in 0..<n {
    let known = match decoder {
      Some(d) => d.symbols.get(id)
      None => None
    }
    match known {
      Some(bytes) => result[id] = bytes
      None => {
        pending.push(id)
        buffers.push(@buffer.Buffer::Buffer())
      }
    }
  }
  let mut offset = 0
  while offset < size {
    let span = width.min(size - offset)
    let data = Array::makei(inputs.length(), i => {
      let bytes = inputs[i]
      if bytes.length() == 0 {
        Array::make(span, 0)
      } else {
        Array::makei(span, j => bytes[offset + j].to_int())
      }
    })
    let values = match tape.apply_rows(data) {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    for i, id in pending {
      match decoder {
        None =>
          for x in values[id] {
            buffers[i].write_byte(x.to_byte())
          }
        Some(_) =>
          buffers[i].write_bytesview(encoded_payload(p, values, id, span)[:])
      }
    }
    offset += span
  }
  for i, id in pending {
    result[id] = buffers[i].to_bytes()
  }
  Ok(Some(result))
}

///|
fn compile_rows(
  rows : Array[Map[Int32, Int32]],
  p : Parameters,
  limits : ExecutionLimits,
) -> Result[RowTape?, RaptorError] {
  let tape : RowTape = {
    ops: [],
    outputs: Array::make(p.total, 0),
    checks: [],
  }
  match
    sparse_solve(
      rows,
      zero_matrix(rows.length(), 0),
      p.total,
      limits.dense_entries,
      coefficient_limit=limits.sparse_entries,
      record=tape,
    ) {
    Err(e) => return Err(e)
    Ok(None) => return Ok(None)
    Ok(Some(_)) => ()
  }
  rows.clear()
  Ok(Some(tape))
}

///|
fn RowTape::apply_rows(
  tape : RowTape,
  data : Array[Array[Int32]],
) -> Result[Array[Array[Int32]], RaptorError] {
  for i = 0; i < tape.ops.length(); i = i + 2 {
    let dst = tape.ops[i]
    let packed = tape.ops[i + 1]
    let src = packed >> 8
    let scalar = packed & 255
    if dst == src {
      scale_row(data[dst], scalar, 0)
    } else {
      add_scaled(data[dst], data[src], scalar, 0)
    }
  }
  for row in tape.checks {
    for x in data[row] {
      if x != 0 {
        return Err(InconsistentEquations)
      }
    }
  }
  let values = tape.outputs.map(i => data[i])
  Ok(values)
}
