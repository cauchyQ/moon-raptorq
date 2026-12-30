///|
fn main raise {
  let k = 56403
  let size = @string.parse_int(@env.get_env_var("RQ_T").unwrap_or("1024"))
  if @env.get_env_var("RQ_RANGES") == Some("1") {
    check_ranges(k, size)
    return
  }
  let source = Array::makei(k, i => {
    Bytes::makei(size, j => {
      ((i * 17 + j * 23 + i / 256 + j / 256) % 256).to_byte()
    })
  })
  let enc = @rq.StandardBlockEncoder::new(source).unwrap()
  let rx = @rq.StandardBlockDecoder::new(k, size).unwrap()
  let mut lost = 0
  for i in 0..<k {
    if i % 10 == 0 {
      lost += 1
    } else {
      ignore(rx.push(i, source[i]).unwrap())
    }
  }
  for i in k..<(k + lost + 16) {
    ignore(rx.push(i, enc.symbol(i).unwrap()).unwrap())
  }
  let result = rx.decode().unwrap().unwrap()
  for i in 0..<k {
    if result[i] != source[i] {
      abort("recovery mismatch")
    }
  }
  println("PASS K=56403 T=\{size} lost=\{lost} overhead=16")
}

///|
fn sample(id : Int32, off : Int32, n : Int32) -> Bytes {
  Bytes::makei(n, j => {
    let x = off + j
    ((id * 17 + x * 23 + id / 256 + x / 256) % 256).to_byte()
  })
}

///|
fn check_ranges(k : Int32, size : Int32) -> Unit {
  if size != 65535 {
    abort("range probe expects maximum T")
  }
  let received = []
  let missing = []
  for i in 0..<k {
    if i % 10 == 0 {
      missing.push(i)
    } else {
      received.push(i)
    }
  }
  let repairs = Array::makei(missing.length() + 16, i => k + i)
  for id in repairs {
    received.push(id)
  }
  let tx = @rq.StripePlan::new(k, size, Array::makei(k, i => i), repairs)
    .unwrap()
    .unwrap()
  let rx = @rq.StripePlan::new(k, size, received, missing).unwrap().unwrap()
  for (lo, hi) in [(65527, 65535), (0, 8), (253, 261)] {
    let packets = Map([])
    tx
    .run(lo, hi, (id, off, n) => Ok(sample(id, off, n)), (id, off, part) => {
      if off != lo {
        abort("unexpected offset")
      }
      packets[id] = part
      Ok(())
    })
    .unwrap()
    let seen = Map([])
    rx
    .run(
      lo,
      hi,
      (id, off, n) => {
        if id < k {
          Ok(sample(id, off, n))
        } else {
          Ok(packets[id])
        }
      },
      (id, off, part) => {
        if off != lo || id % 10 != 0 || part != sample(id, lo, hi - lo) {
          abort("range mismatch")
        }
        seen[id] = true
        Ok(())
      },
    )
    .unwrap()
    if seen.length() != missing.length() {
      abort("incomplete recovery")
    }
    println("PASS K=56403 T=65535 lost=5641 range=[\{lo},\{hi})")
  }
}
