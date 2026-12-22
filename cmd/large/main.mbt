///|
fn main raise {
  let k = 56403
  let size = @string.parse_int(@env.get_env_var("RQ_T").unwrap_or("1024"))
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
