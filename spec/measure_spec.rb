require "spec_helper"
require "chunky_png"
require "tmpdir"
require "open3"
require "rbconfig"
require_relative "../lib/ruby_figma_bridge/cli"
require_relative "../scripts/figma-measure"

RSpec.describe RubyFigmaBridge::Measure do
  around { |example| Dir.mktmpdir { |tmp| @tmp = tmp; example.run } }

  def save_png(name, width, height, color)
    path = File.join(@tmp, name)
    ChunkyPNG::Image.new(width, height, color).save(path)
    path
  end

  def white_black_pair(width = 4, height = 4)
    design = save_png("design-#{width}x#{height}.png", width, height, ChunkyPNG::Color::WHITE)
    render = save_png("render-#{width}x#{height}.png", width, height, ChunkyPNG::Color::BLACK)
    [design, render]
  end

  it "clips negative and overflowing bboxes to the real canvas intersection" do
    design, render = white_black_pair
    result = described_class.diff_per_regions(
      design: design, render: render, driver: "chunky_png",
      targets: [{ name: "negative", x: -2, y: 0, w: 4, h: 2 }]
    )
    region = result[:regions].first
    expect(region[:bbox]).to eq(x: 0, y: 0, w: 2, h: 2)
    expect(region[:samples]).to eq(4)
    expect(region[:mismatch_pct]).to eq(100.0)
    expect(region[:clipped]).to be(true)
    expect(region[:requested_bbox]).to eq(x: -2, y: 0, w: 4, h: 2)

    explicit = described_class.diff_per_regions(
      design: design, render: render, driver: "chunky_png",
      targets: [{ name: "explicit", x: 0, y: 0, w: 2, h: 2 }]
    )[:regions].first
    expect(region[:mismatch_pct]).to eq(explicit[:mismatch_pct])
    expect(region[:mean]).to eq(explicit[:mean])
    expect(region[:samples]).to eq(explicit[:samples])
  end

  it "reports fully outside targets in skipped instead of reading wrapped Ruby indexes" do
    design, render = white_black_pair
    result = described_class.diff_per_regions(
      design: design, render: render, driver: "chunky_png",
      targets: [
        { name: "left", x: -10, y: 0, w: 2, h: 2 },
        { name: "right", x: 99, y: 0, w: 2, h: 2 }
      ]
    )
    expect(result[:regions]).to be_empty
    expect(result[:skipped].map { |item| item[:name] }).to contain_exactly("left", "right")
    expect(result[:skipped].map { |item| item[:reason] }.uniq).to eq(["outside_canvas"])
  end

  it "clips right and bottom overhang and preserves center colors" do
    design, render = white_black_pair
    region = described_class.diff_per_regions(
      design: design, render: render, driver: "chunky_png",
      targets: [{ name: "corner", x: 3, y: 3, w: 5, h: 5 }]
    )[:regions].first
    expect(region[:bbox]).to eq(x: 3, y: 3, w: 1, h: 1)
    expect(region[:samples]).to eq(1)
    expect(region[:center_design]).to eq("#ffffff")
    expect(region[:center_render]).to eq("#000000")
  end

  it "validates targets and the large-image guard" do
    design, render = white_black_pair
    expect { described_class.diff_per_regions(design: design, render: render, targets: []) }
      .to raise_error(RubyFigmaBridge::DiffError, /非空数组/)
    expect { described_class.diff_per_regions(design: design, render: render, targets: [{ x: 0, y: 0, w: 0, h: 2 }]) }
      .to raise_error(RubyFigmaBridge::DiffError, /w\/h/)
    expect { described_class.diff_per_regions(design: design, render: render, driver: "chunky_png", max_pixels: 1,
      targets: [{ x: 0, y: 0, w: 1, h: 1 }]) }
      .to raise_error(RubyFigmaBridge::DiffError, /max_pixels/)
  end

  it "extracts root and nested metadata targets in request order with one frame-offset subtraction" do
    xml = File.join(@tmp, "meta.xml")
    File.write(xml, <<~XML)
      <frame id="52:2" name="root" x="100" y="50" width="200" height="200">
        <frame id="52:3" name="child" x="10" y="20" width="30" height="40">
          <text id="52:4" name="label" x="5" y="6" width="20" height="10" />
        </frame>
      </frame>
    XML
    targets = targets_from_meta_xml(xml, ["52:2", "52:4", "52:3"], [100, 50])
    expect(targets.map { |t| t["name"] }).to eq(["root", "label", "child"])
    expect(targets[0]).to include("x" => 0, "y" => 0, "w" => 200, "h" => 200)
    expect(targets[1]).to include("x" => 15, "y" => 26, "w" => 20, "h" => 10)
    expect(targets[2]).to include("x" => 10, "y" => 20, "w" => 30, "h" => 40)
    expect { targets_from_meta_xml(xml, ["missing"], [100, 50]) }
      .to raise_error(ArgumentError, /不在 metadata/)
  end

  it "rejects missing geometry and uncertain rotated metadata instead of guessing" do
    xml = File.join(@tmp, "invalid-meta.xml")
    File.write(xml, '<frame id="1:1" name="root" x="0" y="0"><frame id="1:2" name="child" x="0" y="0" width="10" height="10" rotation="-10" /></frame>')
    expect { targets_from_meta_xml(xml, ["1:1"], [0, 0]) }
      .to raise_error(ArgumentError, /缺少 bbox 属性/)
    expect { targets_from_meta_xml(xml, ["1:2"], [0, 0]) }
      .to raise_error(ArgumentError, /targets_json/)
  end

  it "parses a single target object and line-delimited targets with comments" do
    one = parse_targets_text('{"name":"one","x":0,"y":0,"w":1,"h":1}')
    expect(one.length).to eq(1)
    expect(one.first["name"]).to eq("one")
    many = parse_targets_text("# comment\n{\"name\":\"a\",\"x\":0,\"y\":0,\"w\":1,\"h\":1}\n\n{\"name\":\"b\",\"x\":1,\"y\":1,\"w\":1,\"h\":1}\n")
    expect(many.map { |t| t["name"] }).to eq(%w[a b])
  end

  it "exposes the measure short command and runs the actual CLI" do
    expect(RubyFigmaBridge::CLI::SUBCOMMANDS["measure"]).to eq("figma-measure")
    design, render = white_black_pair
    out, err, status = Open3.capture3(
      RbConfig.ruby, "bin/ruby-figma-bridge", "measure",
      "--design=#{design}", "--render=#{render}", "--driver=chunky_png",
      "--targets_json=[{\"name\":\"pixel\",\"x\":0,\"y\":0,\"w\":1,\"h\":1}]", "--json=true"
    )
    expect(status.success?).to be(true), "#{out}\n#{err}"
    result = JSON.parse(out)
    expect(result["regions"].length).to eq(1)
    expect(result["regions"].first["samples"]).to eq(1)
    expect(result).to have_key("skipped")
  end

  it "keeps skipped JSON but exits nonzero when every CLI target is outside the canvas" do
    design, render = white_black_pair
    out, err, status = Open3.capture3(
      RbConfig.ruby, "bin/ruby-figma-bridge", "measure",
      "--design=#{design}", "--render=#{render}", "--driver=chunky_png",
      "--targets_json=[{\"name\":\"outside\",\"x\":-5,\"y\":0,\"w\":2,\"h\":2}]", "--json=true"
    )
    expect(status.exitstatus).to eq(1), "#{out}\n#{err}"
    result = JSON.parse(out)
    expect(result["regions"]).to be_empty
    expect(result["skipped"].first).to include("name" => "outside", "reason" => "outside_canvas")
    expect(err).to be_empty
  end

  context "with real vips" do
    before do
      skip "系统没有 vips CLI" unless RubyFigmaBridge::PixelDiff.vips_available?
    end

    it "normalizes RGBA on both sides and allows slashes in target names" do
      design = save_png("rgba.png", 4, 4, ChunkyPNG::Color.rgba(200, 200, 200, 127))
      render = save_png("rgb.png", 4, 4, ChunkyPNG::Color.rgb(99, 99, 99))
      targets = [{ name: "icon/primary", x: 0, y: 0, w: 4, h: 4 }]
      vips = described_class.diff_per_regions(design: design, render: render, targets: targets, driver: "vips")
      chunky = described_class.diff_per_regions(design: design, render: render, targets: targets, driver: "chunky_png")
      expect(vips[:regions].first[:samples]).to eq(16)
      expect((vips[:regions].first[:mismatch_pct] - chunky[:regions].first[:mismatch_pct]).abs).to be <= 0.2
      expect((vips[:regions].first[:mean] - chunky[:regions].first[:mean]).abs).to be <= 1.0
    end

    it "embeds a shorter resized render before measuring a bottom-edge target" do
      design = save_png("tall-design.png", 4, 8, ChunkyPNG::Color::WHITE)
      render = save_png("short-render.png", 2, 2, ChunkyPNG::Color::BLACK)
      result = described_class.diff_per_regions(
        design: design, render: render, driver: "vips",
        targets: [
          { name: "bottom/edge", x: 0, y: 6, w: 4, h: 2 },
          { name: "outside", x: -5, y: 0, w: 2, h: 2 }
        ]
      )
      expect(result[:resize][:needed]).to be(true)
      expect(result[:regions].length).to eq(1)
      expect(result[:regions].first[:bbox]).to eq(x: 0, y: 6, w: 4, h: 2)
      expect(result[:regions].first[:samples]).to eq(8)
      expect(result[:skipped].map { |item| item[:name] }).to eq(["outside"])
    end

    it "preserves mean, max and mismatch count for a one-pixel target" do
      design, render = white_black_pair(1, 1)
      region = described_class.diff_per_regions(
        design: design, render: render, driver: "vips",
        targets: [{ name: "single", x: 0, y: 0, w: 1, h: 1 }]
      )[:regions].first
      expect(region).to include(samples: 1, mismatch_pixels: 1, mismatch_pct: 100.0, mean: 255.0, max: 255.0)
    end

    it "rejects perceptual explicitly instead of silently downgrading" do
      design, render = white_black_pair
      expect { described_class.diff_per_regions(design: design, render: render, driver: "vips", metric: "perceptual",
        targets: [{ x: 0, y: 0, w: 1, h: 1 }]) }
        .to raise_error(RubyFigmaBridge::DiffError, /不支持 perceptual/)
    end
  end
end
