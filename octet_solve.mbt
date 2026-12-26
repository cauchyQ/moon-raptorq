///|
/// For T=1, eliminate binary rows first. Each pivot depends only on earlier
/// pivots and inactive columns. Defer the H non-binary rows until the binary
/// system has at most H free variables.
fn octet_solve(
  p : Parameters,
  ids : Array[Int32],
  payload : Array[Int32],
  limits : ExecutionLimits,
) -> Result[Array[Bytes]?, RaptorError] {
  let rows : Array[Array[Int32]] = Array::makei(p.ldpc, _ => [])
  let rhs = Array::make(p.ldpc, 0)
  let width = p.lt - p.ldpc
  for column in 0..<width {
    let step = 1 + column / p.ldpc
    let mut r = column % p.ldpc
    for _ in 0..<3 {
      rows[r].push(column)
      r = (r + step) % p.ldpc
    }
  }
  for r in 0..<p.ldpc {
    rows[r].push(width + r)
    rows[r].push(p.lt + r % p.pi)
    rows[r].push(p.lt + (r + 1) % p.pi)
  }
  let mut count = p.lt * 3
  for i, id in ids {
    let terms = encoding_indices(p, id)
    count += terms.length()
    if count > limits.sparse_entries {
      return Err(ResourceLimit("octet incidence budget"))
    }
    rows.push(terms)
    rhs.push(payload[i])
  }
  // LT and PI walks visit separate columns without repetition.
  let adjacent : Array[Array[Int32]] = Array::makei(p.lt, _ => [])
  let buckets : Array[Array[Int32]] = Array::makei(p.lt + 1, _ => [])
  let degree = Array::make(rows.length(), 0)
  for i, terms in rows {
    for col in terms {
      if col < p.lt {
        adjacent[col].push(i)
        degree[i] += 1
      }
    }
    buckets[degree[i]].push(i)
  }
  let order : Array[Int32] = []
  for col in p.lt..<p.total {
    order.push(col)
  }
  let live = Array::make(p.lt, true)
  let used = Array::make(rows.length(), false)
  let pivots : Array[(Int32, Int32)] = []
  while true {
    let mut selected = -1
    for d in 1..<buckets.length() {
      while buckets[d].pop() is Some(r) {
        if degree[r] == d && !used[r] {
          selected = r
          break
        }
      }
      if selected >= 0 {
        break
      }
    }
    if selected < 0 {
      break
    }
    used[selected] = true
    let mut pivot = -1
    for col in rows[selected] {
      if col >= p.lt || !live[col] {
        continue
      }
      live[col] = false
      if pivot < 0 {
        pivot = col
      } else {
        order.push(col)
      }
      for r in adjacent[col] {
        degree[r] -= 1
        if degree[r] > 0 && !used[r] {
          buckets[degree[r]].push(r)
        }
      }
    }
    pivots.push((pivot, selected))
  }
  for col in 0..<p.lt {
    if live[col] {
      order.push(col)
    }
  }
  let n = order.length()
  let words = (n + 31) / 32
  if n > limits.dense_entries / n || words > limits.sparse_entries / p.total {
    return Err(ResourceLimit("octet residual budget"))
  }
  let masks = zero_matrix(p.total, words)
  let constants = Array::make(p.total, 0)
  for i, col in order {
    masks[col][i / 32] = 1 << (i % 32)
  }
  for (col, r) in pivots {
    let mask = masks[col]
    let mut value = rhs[r]
    for term in rows[r] {
      if term == col {
        continue
      }
      let src = masks[term]
      for j in 0..<words {
        mask[j] = mask[j] ^ src[j]
      }
      value = value ^ constants[term]
    }
    constants[col] = value
  }
  let basis : Array[Array[Int32]?] = Array::make(n, None)
  let values = Array::make(n, 0)
  for r, terms in rows {
    if used[r] {
      continue
    }
    let mask = Array::make(words, 0)
    let mut value = rhs[r]
    for term in terms {
      let src = masks[term]
      for j in 0..<words {
        mask[j] = mask[j] ^ src[j]
      }
      value = value ^ constants[term]
    }
    let mut pos = 0
    while pos < words {
      if mask[pos] == 0 {
        pos += 1
        continue
      }
      let i = pos * 32 + mask[pos].ctz()
      match basis[i] {
        None => {
          basis[i] = Some(mask)
          values[i] = value
          break
        }
        Some(src) => {
          for j in pos..<words {
            mask[j] = mask[j] ^ src[j]
          }
          value = value ^ values[i]
        }
      }
    }
    if pos == words && value != 0 {
      return Err(InconsistentEquations)
    }
  }
  // An affine expression is (constant octet, binary free-variable mask).
  // H <= 16, so one Int32 suffices for the mask.
  let free = Array::make(p.total, 0)
  let mut h = 0
  for i = n - 1; i >= 0; i = i - 1 {
    let col = order[i]
    match basis[i] {
      None => {
        if h == p.hdpc {
          return Ok(None)
        }
        free[col] = 1 << h
        h += 1
      }
      Some(mask) => {
        constants[col] = values[i]
        for j in (i / 32)..<words {
          let mut bits = mask[j]
          while bits != 0 {
            let k = j * 32 + bits.ctz()
            if k != i {
              free[col] = free[col] ^ free[order[k]]
              constants[col] = constants[col] ^ constants[order[k]]
            }
            bits = bits & (bits - 1)
          }
        }
      }
    }
  }
  for (col, r) in pivots {
    constants[col] = rhs[r]
    for term in rows[r] {
      if term != col {
        free[col] = free[col] ^ free[term]
        constants[col] = constants[col] ^ constants[term]
      }
    }
  }
  // Apply GAMMA by forward recurrence, then MT, without materializing HDPC.
  let residual = zero_matrix(p.hdpc, h + 1)
  let state = Array::make(h + 1, 0)
  let last = p.extended + p.ldpc - 1
  for col in 0..<(last + 1) {
    scale_row(state, 2, 0)
    state[h] = state[h] ^ constants[col]
    for j in 0..<h {
      state[j] = state[j] ^ ((free[col] >> j) & 1)
    }
    if col < last {
      let x = (col + 1).reinterpret_as_uint()
      let a = standard_random(x, 6, p.hdpc)
      let b = (a + 1 + standard_random(x, 7, p.hdpc - 1)) % p.hdpc
      add_scaled(residual[a], state, 1, 0)
      add_scaled(residual[b], state, 1, 0)
    }
  }
  let small_rhs = zero_matrix(p.hdpc, 1)
  for i, row in residual {
    add_scaled(row, state, field_power(2, i), 0)
    let col = last + 1 + i
    for j in 0..<h {
      row[j] = row[j] ^ ((free[col] >> j) & 1)
    }
    small_rhs[i][0] = row.pop().unwrap() ^ constants[col]
  }
  let solution = match solve(residual, small_rhs, h) {
    Err(e) => return Err(e)
    Ok(None) => return Ok(None)
    Ok(Some(x)) => x
  }
  Ok(
    Some(
      Array::makei(p.total, col => {
        let mut x = constants[col]
        let mut mask = free[col]
        while mask != 0 {
          x = x ^ solution[mask.ctz()][0]
          mask = mask & (mask - 1)
        }
        Bytes::from_array([x.to_byte()])
      }),
    ),
  )
}
