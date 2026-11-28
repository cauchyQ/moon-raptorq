///|
fn recovery_probe(k : Int32, trials : Int32, seed : Int32) -> Unit {
  if k < 1 || k > 56403 || trials < 1 || seed < 1 {
    abort("invalid K prime, trial count, or seed")
  }
  let source = Array::makei(k, i => {
    Bytes::from_array([(i * 17 + i / 251).to_byte()])
  })
  let limits = @rq.ExecutionLimits::new(sparse_entries=33554432).unwrap()
  let encoder = @rq.StandardBlockEncoder::new(source, limits~).unwrap()
  let mut state = seed.reinterpret_as_uint() ^
    k.reinterpret_as_uint() ^
    0x9e3779b9U
  let unique_failures = Array::make(3, 0)
  let independent_failures = Array::make(3, 0)
  let collision_failures = Array::make(3, 0)
  for _ in 0..<trials {
    let receiver = @rq.StandardBlockDecoder::new(k, 1, limits~).unwrap()
    let ids : Map[Int32, Bool] = Map([])
    let distinct_failure = Array::make(3, false)
    let mut draws = 0
    let draw_counts = Array::make(3, 0)
    while ids.length() < k + 2 {
      state = state ^ (state << 13)
      state = state ^ (state >> 17)
      state = state ^ (state << 5)
      let esi = (state >> 8).reinterpret_as_int()
      draws += 1
      if !ids.contains(esi) {
        ids[esi] = true
        receiver.push(esi, encoder.symbol(esi).unwrap()).unwrap() |> ignore
        let surplus = ids.length() - k
        if surplus >= 0 {
          let failed = match receiver.decode() {
            Ok(Some(restored)) => {
              if restored != source {
                abort("K'=\{k}: incorrect decoded bytes")
              }
              false
            }
            Ok(None) => true
            Err(error) => abort("K'=\{k}: " + error.message())
          }
          distinct_failure[surplus] = failed
          if failed {
            unique_failures[surplus] += 1
          }
        }
      }
      if draws >= k && draws <= k + 2 {
        draw_counts[draws - k] = ids.length()
      }
    }
    for extra in 0..<3 {
      let surplus = draw_counts[extra] - k
      if surplus < 0 {
        collision_failures[extra] += 1
        independent_failures[extra] += 1
      } else if distinct_failure[surplus] {
        independent_failures[extra] += 1
      }
    }
  }
  println(
    Json::object(
      Map([
        ("k_prime", Json::number(k.to_double())),
        ("trials", Json::number(trials.to_double())),
        ("seed", Json::number(seed.to_double())),
        ("distinct_failures", counts_json(unique_failures)),
        ("independent_failures", counts_json(independent_failures)),
        ("collision_failures", counts_json(collision_failures)),
      ]),
    ).stringify(),
  )
}

///|
fn counts_json(counts : Array[Int32]) -> Json {
  Json::array(counts.map(count => Json::number(count.to_double())))
}
