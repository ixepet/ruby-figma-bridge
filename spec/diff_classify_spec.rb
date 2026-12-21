# spec/diff_classify_spec.rb — 区域差异类型判定（像素→文字归因）：
# offset(dx,dy) / color(from,to hex) / missing / extra / text_edge / 兜底，
# 以及驱动集成（Result.regions、to_h_compat、regions=false）、vips 恒 nil、
# DiffAttribution 真实分支、figma-diff 脚本 E2E。fixture 全部程序化生成。
require "spec_helper"
require "json"
require "tmpdir"
require "open3"

RSpec.describe RubyFigmaBridge::DiffClassify do
  before(:all) do
    begin
      require "chunky_png"
    rescue LoadError
      skip "chunky_png gem 未安装"
    end
  end

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def pack(r, g, b) = (r << 24) | (g << 16) | (b << 8) | 0xFF

  def canvas(w, h) = Array.new(w * h, pack(0, 0, 0))

  def put_block(px, w, x0, y0, bw, bh, rgb)
    y0.upto(y0 + bh - 1) { |y| x0.upto(x0 + bw - 1) { |x| px[y * w + x] = pack(*rgb) } }
    px
  end

  # bandmean 口径的 mismatch 掩码（与驱动一致：严格大于）
  def band_mask(d, r, w, h, th = 8)
    Array.new(w * h) do |i|
      p1 = d[i]; p2 = r[i]
      diff = (((p1 >> 24) & 0xFF) - ((p2 >> 24) & 0xFF)).abs +
             (((p1 >> 16) & 0xFF) - ((p2 >> 16) & 0xFF)).abs +
             (((p1 >> 8) & 0xFF) - ((p2 >> 8) & 0xFF)).abs
      diff / 3.0 > th ? 255 : 0
    end
  end

  # 掩码切分 + 逐区域判定（与驱动 build_regions 同链路）
  def extract_and_classify(d, r, w, h, **opts)
    mask = band_mask(d, r, w, h)
    RubyFigmaBridge::DiffRegions.extract(mask, w, h).map do |rg|
      described_class.classify(d, r, w, h, rg, **opts)
    end
  end

  describe "offset：色块平移" do
    it "40px 色块右移 6px → 每个边缘带判为 offset 且 dx=6" do
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [230, 40, 40])
      r = canvas(120, 120); put_block(r, 120, 36, 30, 40, 40, [230, 40, 40])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs).not_to be_empty
      expect(regs.map { |x| x[:kind] }.uniq).to eq(["offset"])
      expect(regs[0][:details][:dx]).to eq(6)
      expect(regs[0][:details][:dy]).to eq(0)
      expect(regs[0][:suggested_recipe]).to eq("move")
      expect(regs[0][:likely_cause]).to include("右移 6px")
    end

    it "斜向位移 dx/dy 同时给出" do
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [200, 200, 60])
      r = canvas(120, 120); put_block(r, 120, 26, 34, 40, 40, [200, 200, 60])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      offs = regs.select { |x| x[:kind] == "offset" }
      expect(offs).not_to be_empty
      expect(offs.map { |x| [x[:details][:dx], x[:details][:dy]] }.uniq).to eq([[-4, 4]])
      expect(offs[0][:likely_cause]).to include("左移 4px").and include("下移 4px")
    end
  end

  describe "color：同位换色" do
    it "纯色块换色 → color，from=渲染均色、to=设计均色（hex 正确）" do
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [255, 40, 40])
      r = canvas(120, 120); put_block(r, 120, 30, 30, 40, 40, [40, 200, 40])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs.size).to eq(1)
      c = regs[0]
      expect(c[:kind]).to eq("color")
      expect(c[:details][:to]).to eq("#FF2828")
      expect(c[:details][:from]).to eq("#28C828")
      expect(c[:suggested_recipe]).to eq("set_fill")
      expect(c[:likely_cause]).to include("fill")
    end
  end

  describe "offset+color：位移与变色叠加（v0.16.2）" do
    it "右移 6px 且换色（亮度近、色相远）→ offset+color，dx 与色值对齐全给出" do
      # 蓝 (40,120,240) 亮度≈110 vs 红 (200,60,70) 亮度≈103：颜色敏感位移匹配解释不了，
      # 亮度对齐能——正是旧版退化 unknown 的场景
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [40, 120, 240])
      r = canvas(120, 120); put_block(r, 120, 36, 30, 40, 40, [200, 60, 70])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      combined = regs.select { |x| x[:kind] == "offset+color" }
      expect(combined).not_to be_empty
      c = combined.first
      expect(c[:details][:dx]).to eq(6)
      expect(c[:details][:dy]).to eq(0)
      # from/to 为重叠区均色（含少量背景采样，蓝主色红主色方向正确即可，不锁精确值）
      expect(c[:details][:from]).to match(/\A#[0-9A-F]{6}\z/)
      expect(c[:details][:from][1, 2].to_i(16)).to be > c[:details][:from][3, 2].to_i(16)
      expect(c[:details][:to]).to match(/\A#[0-9A-F]{6}\z/)
      expect(c[:details][:to][5, 2].to_i(16)).to be > c[:details][:to][1, 2].to_i(16)
      expect(c[:details][:dist]).to be > 24
      expect(c[:suggested_recipe]).to eq("move+set_fill")
      expect(c[:likely_cause]).to include("右移 6px").and include("颜色不符")
      # 不再是 unknown 兜底
      expect(regs.map { |x| x[:kind] }).not_to include("unknown")
    end
  end

  describe "missing / extra：一侧为背景" do
    it "设计有白色块、渲染删除 → missing（flag_manual，v0.15.1 起像素推不出创建内容）" do
      d = canvas(120, 120); put_block(d, 120, 40, 40, 30, 30, [245, 245, 245])
      r = canvas(120, 120)
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs.size).to eq(1)
      expect(regs[0][:kind]).to eq("missing")
      expect(regs[0][:details][:design_lum]).to be > 200
      expect(regs[0][:details][:render_lum]).to be < 1
      expect(regs[0][:suggested_recipe]).to eq("flag_manual")
    end

    it "反向（渲染多出一块）→ extra（remove_node）" do
      d = canvas(120, 120)
      r = canvas(120, 120); put_block(r, 120, 40, 40, 30, 30, [245, 245, 245])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs[0][:kind]).to eq("extra")
      expect(regs[0][:suggested_recipe]).to eq("remove_node")
    end
  end

  describe "text_edge：细结构" do
    it "白块边缘环变暗（AA 差异）→ text_edge，密度低且细节非空" do
      d = canvas(120, 120); put_block(d, 120, 50, 50, 20, 20, [255, 255, 255])
      r = canvas(120, 120); put_block(r, 120, 50, 50, 20, 20, [255, 255, 255])
      20.times do |i|
        r[50 * 120 + 50 + i] = pack(200, 200, 200)
        r[69 * 120 + 50 + i] = pack(200, 200, 200)
        r[(50 + i) * 120 + 50] = pack(200, 200, 200)
        r[(50 + i) * 120 + 69] = pack(200, 200, 200)
      end
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs.size).to eq(1)
      expect(regs[0][:kind]).to eq("text_edge")
      expect(regs[0][:details][:density]).to be < 0.5
      expect(regs[0][:details][:thin_ratio]).to be > 0.8
      expect(regs[0][:likely_cause]).to match(/字体|抗锯齿/)
    end

    it "1px 竖条渲染加粗为 2px（字重差异）→ text_edge 而非 extra" do
      d = canvas(120, 120); put_block(d, 120, 30, 20, 1, 30, [255, 255, 255])
      r = canvas(120, 120); put_block(r, 120, 30, 20, 2, 30, [255, 255, 255])
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs[0][:kind]).to eq("text_edge")
      expect(regs[0][:details]).not_to be_empty
    end
  end

  describe "细横条纹错位（offset 或 text_edge 之一，细节非空）" do
    it "周期横条纹下移 2px → offset dy=2 或 text_edge" do
      d = canvas(120, 120)
      (10..109).step(6) { |y| (10..109).each { |x| d[y * 120 + x] = pack(250, 250, 250) } }
      r = canvas(120, 120)
      (12..111).step(6) { |y| (10..109).each { |x| r[y * 120 + x] = pack(250, 250, 250) } }
      regs = extract_and_classify(d, r, 120, 120, threshold: 8, metric: "bandmean")
      expect(regs).not_to be_empty
      expect(%w[offset text_edge]).to include(regs[0][:kind])
      expect(regs[0][:details]).not_to be_empty
      expect(regs[0][:details]).to include(:dx, :dy) if regs[0][:kind] == "offset"
      expect(regs[0][:details]).to include(:density, :thin_ratio) if regs[0][:kind] == "text_edge"
    end
  end

  describe "兜底 unknown" do
    it "退化 bbox（越界裁空）→ unknown，保留人工看热力图文案" do
      d = canvas(120, 120)
      r = canvas(120, 120)
      c = described_class.classify(d, r, 120, 120, { bbox: { x: 119, y: 119, w: 0, h: 0 } },
                                   threshold: 8, metric: "bandmean")
      expect(c[:kind]).to eq("unknown")
      expect(c[:likely_cause]).to include("热力图")
      expect(c[:suggested_recipe]).to be_nil
    end
  end

  describe "驱动集成（chunky_png）" do
    def save_pair(d, r, w, h)
      dp = File.join(@tmp, "d.png"); rp = File.join(@tmp, "r.png")
      di = ChunkyPNG::Image.new(w, h); ri = ChunkyPNG::Image.new(w, h)
      h.times { |y| w.times { |x| di[x, y] = d[y * w + x]; ri[x, y] = r[y * w + x] } }
      di.save(dp); ri.save(rp)
      [dp, rp]
    end

    def offset_pair
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [230, 40, 40])
      r = canvas(120, 120); put_block(r, 120, 36, 30, 40, 40, [230, 40, 40])
      save_pair(d, r, 120, 120)
    end

    it "bandmean 默认开启 regions，to_h_compat 含 regions 字段" do
      dp, rp = offset_pair
      drv = RubyFigmaBridge::ImageDiff::ChunkyPngDriver.new
      res = drv.compare(design: dp, render: rp, out: File.join(@tmp, "diff.png"), threshold: 8)
      expect(res.regions).to be_an(Array)
      expect(res.regions.first[:kind]).to eq("offset")
      h = res.to_h_compat
      expect(h).to have_key(:regions)
      expect(h[:regions].first[:details][:dx]).to eq(6)
    end

    it "regions=false 时 Result.regions 为 nil" do
      dp, rp = offset_pair
      drv = RubyFigmaBridge::ImageDiff::ChunkyPngDriver.new
      res = drv.compare(design: dp, render: rp, out: nil, threshold: 8, regions: false)
      expect(res.regions).to be_nil
      expect(res.to_h_compat[:regions]).to be_nil
    end

    it "perceptual 路径同样产出 regions（annotated 样式下掩码独立记录）" do
      dp, rp = offset_pair
      drv = RubyFigmaBridge::ImageDiff::ChunkyPngDriver.new
      res = drv.compare(design: dp, render: rp, out: File.join(@tmp, "ann.png"), threshold: 0.1,
                        metric: "perceptual", diff_style: "annotated")
      expect(res.regions).to be_an(Array)
      expect(res.regions.map { |x| x[:kind] }).to all(eq("offset"))
    end

    it "--crops：top 区域三图裁片存盘，region[:crop] 指向 diff 裁图" do
      dp, rp = offset_pair
      dir = File.join(@tmp, "crops")
      drv = RubyFigmaBridge::ImageDiff::ChunkyPngDriver.new
      res = drv.compare(design: dp, render: rp, out: File.join(@tmp, "diff.png"), threshold: 8, crops: dir)
      r0 = res.regions.first
      expect(r0[:crop]).to eq(File.join(dir, "region1_diff.png"))
      expect(File.exist?(r0[:crop])).to be(true)
      expect(File.exist?(r0[:crop_design])).to be(true)
      expect(File.exist?(r0[:crop_render])).to be(true)
      img = ChunkyPNG::Image.from_file(r0[:crop])
      expect([img.width, img.height]).to eq([r0[:bbox][:w], r0[:bbox][:h]])
    end

    it "vips 驱动 regions 恒为 nil（无像素级掩码）" do
      skip "系统没有 vips CLI" unless RubyFigmaBridge::PixelDiff.vips_available?
      dp, rp = offset_pair
      res = RubyFigmaBridge::PixelDiff.compare(design: dp, render: rp, out: nil, driver: "vips")
      expect(res[:regions]).to be_nil
    end
  end

  describe "DiffAttribution 真实分支" do
    it "驱动 regions 直接进入 top_regions，kind/details 透传，不再走 unknown 兜底" do
      d = canvas(120, 120); put_block(d, 120, 30, 30, 40, 40, [230, 40, 40])
      r = canvas(120, 120); put_block(r, 120, 36, 30, 40, 40, [230, 40, 40])
      dp = File.join(@tmp, "d.png"); rp = File.join(@tmp, "r.png")
      di = ChunkyPNG::Image.new(120, 120); ri = ChunkyPNG::Image.new(120, 120)
      120.times { |y| 120.times { |x| di[x, y] = d[y * 120 + x]; ri[x, y] = r[y * 120 + x] } }
      di.save(dp); ri.save(rp)
      res = RubyFigmaBridge::PixelDiff.compare(design: dp, render: rp, out: nil, driver: "chunky_png")
      top = RubyFigmaBridge::DiffAttribution.analyze(res)
      expect(top).not_to be_empty
      expect(top.first[:kind]).to eq("offset")
      expect(top.first[:details]).to eq(dx: 6, dy: 0)
      expect(top.first[:bbox]).to eq(res[:regions].first[:bbox])
      expect(top.first[:crop]).to be_nil # 未开 --crops 不伪造路径
      st = RubyFigmaBridge::DiffAttribution.build_status(res, threshold: 3)
      expect(st[:code]).to eq("DIFF_THRESHOLD_EXCEEDED")
      expect(st[:top_regions].first[:suggested_recipe]).to eq("move")
    end
  end

  describe "scripts/figma-diff.rb E2E（子进程注入参数）" do
    SCRIPT = File.expand_path("../scripts/figma-diff.rb", __dir__)

    def run_cli(*args)
      out, err, status = Open3.capture3(RbConfig.ruby, SCRIPT, *args)
      expect(status.exitstatus).to eq(0)
      [out, err]
    end

    it "单图模式 JSON 含 regions/top_regions，stderr 打人类可读摘要" do
      dp = File.join(@tmp, "d.png"); rp = File.join(@tmp, "r.png")
      di = ChunkyPNG::Image.new(120, 120); ri = ChunkyPNG::Image.new(120, 120)
      40.times { |y| 40.times { |x| di[30 + x, 30 + y] = ChunkyPNG::Color.rgba(230, 40, 40, 255) } }
      40.times { |y| 40.times { |x| ri[36 + x, 30 + y] = ChunkyPNG::Color.rgba(230, 40, 40, 255) } }
      di.save(dp); ri.save(rp)
      out, err = run_cli("--design=#{dp}", "--render=#{rp}", "--out=#{File.join(@tmp, 'diff.png')}",
                         "--driver=chunky_png")
      json = JSON.parse(out)
      expect(json["regions"]).to be_an(Array)
      expect(json["top_regions"]).to be_an(Array)
      expect(json["top_regions"].first["kind"]).to eq("offset")
      expect(json["top_regions"].first["details"]).to eq("dx" => 6, "dy" => 0)
      expect(err).to include("top 区域").and include("右移6px")
      # 旧字段一个不少
      %w[mismatch_pct mismatch_pixels mean max threshold sample_count design_size render_size
         resized resize diff_image driver fallback_used metric aa_pixels_ignored diff_style].each do |k|
        expect(json).to have_key(k)
      end
    end

    it "--json 机器消费模式：stdout 纯 JSON，人类摘要静默（v0.16.2）" do
      dp = File.join(@tmp, "d.png"); rp = File.join(@tmp, "r.png")
      di = ChunkyPNG::Image.new(120, 120); ri = ChunkyPNG::Image.new(120, 120)
      40.times { |y| 40.times { |x| di[30 + x, 30 + y] = ChunkyPNG::Color.rgba(230, 40, 40, 255) } }
      40.times { |y| 40.times { |x| ri[36 + x, 30 + y] = ChunkyPNG::Color.rgba(230, 40, 40, 255) } }
      di.save(dp); ri.save(rp)
      out, err = run_cli("--design=#{dp}", "--render=#{rp}", "--out=#{File.join(@tmp, 'diff.png')}",
                         "--driver=chunky_png", "--json")
      expect(JSON.parse(out)).to have_key("top_regions") # stdout 可直接 parse
      expect(err).not_to include("热力图")
      expect(err).not_to include("top 区域")
    end

    it "--regions=false 时 regions 为 null；--crops 落盘裁图" do
      dp = File.join(@tmp, "d.png"); rp = File.join(@tmp, "r.png")
      di = ChunkyPNG::Image.new(60, 60); ri = ChunkyPNG::Image.new(60, 60)
      20.times { |y| 20.times { |x| di[10 + x, 10 + y] = ChunkyPNG::Color.rgba(240, 240, 240, 255) } }
      di.save(dp); ri.save(rp)
      out, = run_cli("--design=#{dp}", "--render=#{rp}", "--out=#{File.join(@tmp, 'off.png')}",
                     "--driver=chunky_png", "--regions=false")
      expect(JSON.parse(out)["regions"]).to be_nil
      dir = File.join(@tmp, "crops")
      out2, = run_cli("--design=#{dp}", "--render=#{rp}", "--out=#{File.join(@tmp, 'd2.png')}",
                      "--driver=chunky_png", "--crops=#{dir}")
      j2 = JSON.parse(out2)
      expect(j2["regions"].first["kind"]).to eq("missing")
      expect(Dir.children(dir)).to include("region1_diff.png")
      expect(j2["regions"].first["crop"]).to eq(File.join(dir, "region1_diff.png"))
    end
  end
end
