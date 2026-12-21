# spec/batch_diff_spec.rb — reg-cli 风格批量比对：文件名配对、added/deleted 检测、
# 图片级阈值（threshold_rate / threshold_pixel 优先）、update_baseline、JSON/HTML 报告、退出码。
# fixture 全部用 chunky_png 程序化生成。
require "spec_helper"
require "json"
require "tmpdir"
require "fileutils"

RSpec.describe RubyFigmaBridge::BatchDiff do
  before(:all) do
    begin
      require "chunky_png"
    rescue LoadError
      skip "chunky_png gem 未安装"
    end
  end

  around { |ex| Dir.mktmpdir { |tmp| @tmp = tmp; ex.run } }

  def solid(path, w, h, rgb)
    img = ChunkyPNG::Image.new(w, h, ChunkyPNG::Color.rgba(*rgb, 255))
    img.save(path)
    path
  end

  # expected: same.png(灰) diff.png(白) gone.png(黑)；actual: same.png diff.png(白底黑块) new.png(蓝)
  # diff.png 中心 5×5 黑块 → bandmean(8) 下 mismatch_pixels=25、mismatch_pct=25.0
  def build_dirs
    @exp = File.join(@tmp, "expected")
    @act = File.join(@tmp, "actual")
    @diff = File.join(@tmp, "diff_out")
    FileUtils.mkdir_p([@exp, @act])
    solid(File.join(@exp, "same.png"), 10, 10, [120, 120, 120])
    solid(File.join(@act, "same.png"), 10, 10, [120, 120, 120])
    solid(File.join(@exp, "diff.png"), 10, 10, [255, 255, 255])
    img = ChunkyPNG::Image.new(10, 10, ChunkyPNG::Color::WHITE)
    5.times { |y| 5.times { |x| img[x + 2, y + 2] = ChunkyPNG::Color::BLACK } }
    img.save(File.join(@act, "diff.png"))
    solid(File.join(@exp, "gone.png"), 10, 10, [0, 0, 0])
    solid(File.join(@act, "new.png"), 10, 10, [0, 0, 255])
  end

  def run_batch(**opts)
    defaults = { actual: @act, expected: @exp, diff_dir: @diff, driver: "chunky_png" }
    described_class.run(**defaults.merge(opts))
  end

  describe "配对与分类" do
    it "passed/failed/added/deleted 分类与退出码 2" do
      build_dirs
      s = run_batch
      expect(s[:counts]).to eq(total: 4, passed: 1, failed: 1, added: 1, deleted: 1)
      expect(s[:exit_code]).to eq(2)
      by = s[:items].to_h { |i| [i[:name], i] }
      expect(by["same.png"][:status]).to eq("passed")
      expect(by["diff.png"][:status]).to eq("failed")
      expect(by["diff.png"][:mismatch_pixels]).to eq(25)
      expect(by["diff.png"][:mismatch_pct]).to eq(25.0)
      expect(by["new.png"][:status]).to eq("added")
      expect(by["gone.png"][:status]).to eq("deleted")
    end

    it "每对 diff 图输出到 diff_dir（<base>_diff.png）" do
      build_dirs
      run_batch
      expect(File.exist?(File.join(@diff, "diff_diff.png"))).to be(true)
      expect(File.exist?(File.join(@diff, "same_diff.png"))).to be(true)
      expect(Dir.children(@diff).size).to eq(2) # added/deleted 不出 diff 图
    end

    it "全部通过时退出码 0；目录缺失报 DiffError" do
      build_dirs
      s = run_batch(threshold_rate: 50) # 25% < 50% → diff.png 也通过
      expect(s[:counts][:failed]).to eq(0)
      expect(s[:exit_code]).to eq(0)
      expect { described_class.run(actual: File.join(@tmp, "nope"), expected: @exp, diff_dir: @diff) }
        .to raise_error(RubyFigmaBridge::DiffError, /actual 目录不存在/)
    end
  end

  describe "图片级阈值" do
    it "threshold_pixel 判定像素数，且优先于 threshold_rate" do
      build_dirs
      expect(run_batch(threshold_pixel: 25)[:counts][:failed]).to eq(0) # 25 > 25 为假
      expect(run_batch(threshold_pixel: 10, threshold_rate: 99)[:counts][:failed]).to eq(1)
    end

    it "threshold_rate 判定不一致占比 %" do
      build_dirs
      expect(run_batch(threshold_rate: 24.9)[:counts][:failed]).to eq(1)
      expect(run_batch(threshold_rate: 25.0)[:counts][:failed]).to eq(0)
    end
  end

  describe "update_baseline" do
    it "failed+added 复制为基线，deleted 不动；重跑全绿" do
      build_dirs
      s = run_batch(update_baseline: true)
      expect(s[:items].find { |i| i[:name] == "diff.png" }[:baseline_updated]).to be(true)
      expect(s[:items].find { |i| i[:name] == "new.png" }[:baseline_updated]).to be(true)
      expect(File.exist?(File.join(@exp, "new.png"))).to be(true)
      expect(File.exist?(File.join(@exp, "gone.png"))).to be(true) # deleted 不删基线
      expect(File.binread(File.join(@exp, "diff.png"))).to eq(File.binread(File.join(@act, "diff.png")))
      s2 = run_batch
      expect(s2[:counts]).to eq(total: 4, passed: 3, failed: 0, added: 0, deleted: 1)
      expect(s2[:exit_code]).to eq(0)
    end
  end

  describe "批量透传 per-pair 选项" do
    it "driver/metric/threshold/include_aa/diff_style 生效并出现在结果里" do
      build_dirs
      s = run_batch(metric: "perceptual", threshold: 0.1, diff_style: "annotated", include_aa: true)
      item = s[:items].find { |i| i[:name] == "diff.png" }
      expect(item[:metric]).to eq("perceptual")
      expect(item[:diff_style]).to eq("annotated")
      expect(item[:driver]).to eq("chunky_png")
      expect(item[:mismatch_pixels]).to eq(25)
      img = ChunkyPNG::Image.from_file(item[:diff_image])
      expect(img[3, 3]).to eq(0xFFFF00FF) # 白底 vs 黑块：dark-on-light 黄色标注
      expect(s[:options][:include_aa]).to be(true)
    end
  end

  describe "JSON 报告" do
    it "写出自包含机器可读汇总" do
      build_dirs
      json = File.join(@tmp, "reg.json")
      run_batch(json_report: json)
      data = JSON.parse(File.read(json))
      expect(data["counts"]).to eq("total" => 4, "passed" => 1, "failed" => 1, "added" => 1, "deleted" => 1)
      expect(data["exit_code"]).to eq(2)
      expect(data["options"]).to include("metric" => "bandmean", "driver" => "chunky_png")
      item = data["items"].find { |i| i["name"] == "diff.png" }
      expect(item["status"]).to eq("failed")
      expect(item["mismatch_pixels"]).to eq(25)
      expect(item["threshold"]).to eq(8)
    end
  end

  describe "HTML 报告" do
    it "生成自包含报告：徽章、双语标题、三列缩略图相对引用" do
      build_dirs
      rdir = File.join(@tmp, "report")
      html_path = File.join(rdir, "report.html")
      run_batch(report: html_path)
      expect(File.exist?(html_path)).to be(true)
      html = File.read(html_path)
      expect(html).to include("像素 Diff 批量报告", "Pixel Diff Batch Report")
      expect(html).to include('<span class="badge pass">pass</span>')
      expect(html).to include('<span class="badge fail">fail</span>')
      expect(html).to include('<span class="badge new">new</span>')
      expect(html).to include('<span class="badge deleted">deleted</span>')
      expect(html).to include("25.000%")
      # 缩略图复制到报告目录，src 为相对文件名
      expect(html).to include('src="diff.expected.png"')
      expect(html).to include('src="diff.actual.png"')
      expect(html).to include('src="diff.diff.png"')
      %w[diff.expected.png diff.actual.png diff.diff.png same.expected.png].each do |f|
        expect(File.exist?(File.join(rdir, f))).to be(true), "缺少报告目录图片 #{f}"
      end
      expect(html).not_to include("<script") # 无外部/脚本依赖
    end
  end
end
