# spec/image_diff_selector_spec.rb — 驱动选择逻辑（auto/vips/chunky_png、ENV 覆盖、显式缺失报错）
require "spec_helper"

RSpec.describe RubyFigmaBridge::ImageDiff::Selector do
  let(:vips) { RubyFigmaBridge::ImageDiff::VipsDriver }
  let(:chunky) { RubyFigmaBridge::ImageDiff::ChunkyPngDriver }

  around do |ex|
    old = ENV["RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER"]
    old_warned = described_class.instance_variable_get(:@warned)
    ENV.delete("RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER")
    described_class.instance_variable_set(:@warned, nil)
    begin
      ex.run
    ensure
      old ? ENV["RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER"] = old : ENV.delete("RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER")
      described_class.instance_variable_set(:@warned, old_warned)
    end
  end

  describe "auto" do
    it "picks vips when available" do
      allow(vips).to receive(:available?).and_return(true)
      drv, fallback = described_class.resolve(driver: "auto")
      expect(drv).to be_a(vips)
      expect(fallback).to be(false)
    end

    it "falls back to chunky_png without vips" do
      allow(vips).to receive(:available?).and_return(false)
      drv, fallback = nil
      expect {
        drv, fallback = described_class.resolve(driver: "auto")
      }.to output(/falling back to chunky_png/).to_stderr
      expect(drv).to be_a(chunky)
      expect(fallback).to be(true)
    end
  end

  describe "explicit drivers" do
    it "vips missing raises DiffError with install hint, no silent downgrade" do
      allow(vips).to receive(:available?).and_return(false)
      expect { described_class.resolve(driver: "vips") }
        .to raise_error(RubyFigmaBridge::DiffError, /brew install vips/)
    end

    it "chunky_png is chosen even when vips is available" do
      allow(vips).to receive(:available?).and_return(true)
      drv, fallback = described_class.resolve(driver: "chunky_png")
      expect(drv).to be_a(chunky)
      expect(fallback).to be(false)
    end

    it "rejects unknown driver names" do
      expect { described_class.resolve(driver: "magick") }
        .to raise_error(RubyFigmaBridge::DiffError, /未知的 image diff 驱动/)
    end
  end

  describe "ENV override" do
    it "RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER forces chunky_png" do
      allow(vips).to receive(:available?).and_return(true)
      ENV["RUBY_FIGMA_BRIDGE_IMAGE_DIFF_DRIVER"] = "chunky_png"
      drv, _ = described_class.resolve
      expect(drv).to be_a(chunky)
    end
  end

  describe ".status (doctor)" do
    it "reports effective driver and fallback for auto" do
      allow(vips).to receive(:resolve_bin).and_return(nil)
      s = described_class.status
      expect(s[:requested_driver]).to eq("auto")
      expect(s[:effective_driver]).to eq("chunky_png")
      expect(s[:fallback_used]).to be(true)
      expect(s[:vips_available]).to be(false)
    end

    it "reports vips path when present" do
      allow(vips).to receive(:resolve_bin).and_return("/usr/bin/vips")
      s = described_class.status
      expect(s[:effective_driver]).to eq("vips")
      expect(s[:fallback_used]).to be(false)
      expect(s[:vips_path]).to eq("/usr/bin/vips")
    end
  end
end
