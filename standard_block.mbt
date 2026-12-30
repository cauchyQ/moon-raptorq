///|
/// Large-block execution path. Symbols are supplied in RFC interleaved order;
/// TransmissionInfo.source_symbol performs object-to-symbol layout conversion.
struct StandardBlockEncoder {
  k : Int32
  size : Int32
  intermediate : Array[Bytes]
}

///|
fn validate_standard_symbols(
  k : Int32,
  size : Int32,
  limits : ExecutionLimits,
) -> Result[Unit, RaptorError] {
  if k < 1 || k > 56403 || size < 1 || size > 65535 {
    return Err(InvalidParameters("requires K=1..56403 and T=1..65535"))
  }
  // Resource policy, not a restriction on which RFC parameter values are valid.
  if parameters(k).total.to_int64() > limits.symbol_elements {
    return Err(
      ResourceLimit("intermediate symbol elements exceed execution budget"),
    )
  }
  Ok(())
}

///|
pub fn StandardBlockEncoder::new(
  symbols : Array[Bytes],
  limits~ : ExecutionLimits = ExecutionLimits::defaults(),
) -> Result[StandardBlockEncoder, RaptorError] {
  if symbols.is_empty() {
    return Err(InvalidParameters("source block is empty"))
  }
  let k = symbols.length()
  let size = symbols[0].length()
  match validate_standard_symbols(k, size, limits) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  for symbol in symbols {
    if symbol.length() != size {
      return Err(InvalidParameters("unequal source symbol lengths"))
    }
  }
  let p = parameters(k)
  if size == 1 {
    let ids = Array::makei(p.extended, i => i)
    let payload = ids.map(i => if i < k { symbols[i][0].to_int() } else { 0 })
    return match octet_solve(p, ids, payload, limits) {
      Err(e) => Err(e)
      Ok(None) => Err(InconsistentEquations)
      Ok(Some(intermediate)) => Ok({ k, size, intermediate, })
    }
  }
  let rows = sparse_constraints(p)
  let inputs = Array::make(p.ldpc + p.hdpc, b"")
  for id in 0..<p.extended {
    rows.push(sparse_equation(p, id))
    inputs.push(if id < k { symbols[id] } else { b"" })
  }
  match stripe_solve(rows, inputs, p, size, limits, None) {
    Err(e) => Err(e)
    Ok(None) => Err(InconsistentEquations)
    Ok(Some(intermediate)) => Ok({ k, size, intermediate, })
  }
}

///|
pub fn StandardBlockEncoder::symbol(
  self : StandardBlockEncoder,
  esi : Int32,
) -> Result[Bytes, RaptorError] {
  if esi < 0 || esi >= 16777216 {
    return Err(InvalidPacket("ESI must fit 24 bits"))
  }
  let p = parameters(self.k)
  let id = if esi < self.k { esi } else { esi + p.extended - self.k }
  let indices = encoding_indices(p, id)
  let out = @buffer.Buffer::Buffer()
  for i in 0..<self.size {
    let mut x = 0
    for index in indices {
      x = x ^ self.intermediate[index][i].to_int()
    }
    out.write_byte(x.to_byte())
  }
  Ok(out.to_bytes())
}

///|
struct StandardBlockDecoder {
  k : Int32
  size : Int32
  block : Int32
  limits : ExecutionLimits
  symbols : Map[Int32, Bytes]
}

///|
pub fn StandardBlockDecoder::new(
  k : Int32,
  symbol_size : Int32,
  source_block~ : Int32 = 0,
  limits~ : ExecutionLimits = ExecutionLimits::defaults(),
) -> Result[StandardBlockDecoder, RaptorError] {
  if source_block < 0 || source_block > 255 {
    return Err(InvalidParameters("invalid source block number"))
  }
  match validate_standard_symbols(k, symbol_size, limits) {
    Err(e) => Err(e)
    Ok(_) =>
      Ok({
        k,
        size: symbol_size,
        block: source_block,
        limits,
        symbols: Map([]),
      })
  }
}

///|
pub fn StandardBlockDecoder::push(
  self : StandardBlockDecoder,
  esi : Int32,
  payload : Bytes,
) -> Result[Bool, RaptorError] {
  if esi < 0 || esi >= 16777216 || payload.length() != self.size {
    return Err(InvalidPacket("invalid ESI or symbol size"))
  }
  match self.symbols.get(esi) {
    Some(previous) =>
      if previous == payload {
        return Ok(false)
      } else {
        return Err(ConflictingDuplicate(esi))
      }
    None => ()
  }
  if self.symbols.length() >= self.k + 4096 {
    return Err(ResourceLimit("retained symbol budget K+4096"))
  }
  self.symbols[esi] = payload
  Ok(true)
}

///|
/// Number of distinct accepted ESIs, including both source and repair symbols.
pub fn StandardBlockDecoder::received(self : StandardBlockDecoder) -> Int32 {
  self.symbols.length()
}

///|
/// Plan a feedback round after decode returned None. Request enough unused
/// repair ESIs for K + overhead, or one more if the current system lacks rank.
/// This is a snapshot: callers should not run overlapping request rounds.
pub fn StandardBlockDecoder::request_repairs(
  self : StandardBlockDecoder,
  overhead : Int32,
) -> Result[Array[Int32], RaptorError] {
  if overhead < 0 || overhead > 4096 {
    return Err(InvalidParameters("repair overhead outside 0..4096"))
  }
  let count = self.received()
  if count >= self.k + 4096 {
    return Err(ResourceLimit("retained symbol budget K+4096"))
  }
  let need = (self.k + overhead - count).max(1)
  let ids = []
  // K <= 56403. Even skipping every retained ESI stays below 2^24.
  let mut esi = self.k
  while ids.length() < need {
    if !self.symbols.contains(esi) {
      ids.push(esi)
    }
    esi += 1
  }
  Ok(ids)
}

///|
/// Batch recovery preserves retained input on rank deficiency or budget error.
pub fn StandardBlockDecoder::decode(
  self : StandardBlockDecoder,
) -> Result[Array[Bytes]?, RaptorError] {
  if self.symbols.length() < self.k {
    return Ok(None)
  }
  // Exact systematic input needs no equation solving. Extra equations still
  // take the normal path so conflicting information is checked.
  if self.symbols.length() == self.k {
    let source : Array[Bytes] = []
    for id in 0..<self.k {
      match self.symbols.get(id) {
        Some(payload) => source.push(payload)
        None => break
      }
    }
    if source.length() == self.k {
      return Ok(Some(source))
    }
  }
  let p = parameters(self.k)
  if self.size == 1 {
    let ids = []
    let payload = []
    for id in self.k..<p.extended {
      ids.push(id)
      payload.push(0)
    }
    for esi, bytes in self.symbols {
      ids.push(if esi < self.k { esi } else { esi + p.extended - self.k })
      payload.push(bytes[0].to_int())
    }
    return match octet_solve(p, ids, payload, self.limits) {
      Err(e) => Err(e)
      Ok(None) => Ok(None)
      Ok(Some(intermediate)) => {
        let encoder : StandardBlockEncoder = {
          k: self.k,
          size: 1,
          intermediate,
        }
        Ok(Some(Array::makei(self.k, i => encoder.symbol(i).unwrap())))
      }
    }
  }
  let rows = sparse_constraints(p)
  let rhs = Array::make(p.ldpc + p.hdpc, b"")
  for id in self.k..<p.extended {
    rows.push(sparse_equation(p, id))
    rhs.push(b"")
  }
  for esi, payload in self.symbols {
    let id = if esi < self.k { esi } else { esi + p.extended - self.k }
    rows.push(sparse_equation(p, id))
    rhs.push(payload)
  }
  stripe_solve(rows, rhs, p, self.size, self.limits, Some(self))
}

///|
/// Check rank before asking a sender for additional symbols. Returns None
/// if the candidate prefix within max_new is insufficient, Some([]) when
/// already full rank. Prefix growth is geometric, not minimum-cardinality.
/// Does not read payloads or mutate the decoder.
pub fn StandardBlockDecoder::rank_checked_repairs(
  self : StandardBlockDecoder,
  max_new : Int32,
) -> Result[Array[Int32]?, RaptorError] {
  let room = self.k + 4096 - self.received()
  if max_new < 0 || max_new > room {
    return Err(InvalidParameters("repair count exceeds remaining capacity"))
  }
  let ids = []
  for id, _ in self.symbols {
    ids.push(id)
  }
  let extra = []
  let mut next = self.k
  let mut count = (self.k - self.received()).max(0)
  while count <= max_new {
    while extra.length() < count {
      if !self.symbols.contains(next) {
        ids.push(next)
        extra.push(next)
      }
      next += 1
    }
    match StripePlan::new(self.k, self.size, ids, [], limits=self.limits) {
      Err(e) => return Err(e)
      Ok(Some(_)) => return Ok(Some(extra))
      Ok(None) => ()
    }
    if count == max_new {
      break
    }
    count = (count * 2).max(count + 1).min(max_new)
  }
  Ok(None)
}
