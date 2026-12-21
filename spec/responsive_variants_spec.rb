# spec/responsive_variants_spec.rb — "Name @ 360" 响应式 frame 命名约定识别（借鉴 FigmaToCode）
require "spec_helper"

RSpec.describe RubyFigmaBridge::BriefV2 do
  let(:xml) do
    <<~XML
      <canvas id="0:1" name="页面">
        <frame id="4:1" name="Catalog @ 360" x="0" y="0" width="360" height="800">
          <text id="4:2" name="标题" x="0" y="0" width="100" height="20" />
        </frame>
        <frame id="4:3" name="Catalog @768px" x="400" y="0" width="768" height="800" />
        <frame id="4:4" name="Catalog @ 1200" x="1200" y="0" width="1200" height="800" />
        <frame id="5:1" name="Hero @ 360" x="0" y="900" width="360" height="200" />
        <frame id="5:2" name="普通Frame" x="0" y="1200" width="100" height="100" />
      </canvas>
    XML
  end

  def root
    RubyFigmaBridge::LayerLint.parse_tree(xml)
  end

  it "同基名 ≥2 个才成组，按宽度升序，最小宽度为 fallback" do
    result = described_class.detect_responsive_variants(root)
    catalog = result.find { |g| g[:base] == "Catalog" }
    expect(catalog[:variants].map { |v| v[:width] }).to eq([360, 768, 1200])
    expect(catalog[:fallback_width]).to eq(360)
    expect(catalog[:variants].first[:id]).to eq("4:1")
  end

  it "只有一个断点的（Hero @ 360）与无 @ 命名的不成组" do
    bases = described_class.detect_responsive_variants(root).map { |g| g[:base] }
    expect(bases).to eq(["Catalog"])
  end

  it "嵌套层里的变体也能发现" do
    nested = '<frame id="6:0" name="组"><frame id="6:1" name="Card @ 360" /><frame id="6:2" name="Card @ 1200" /></frame>'
    result = described_class.detect_responsive_variants(RubyFigmaBridge::LayerLint.parse_tree(nested))
    expect(result.map { |g| g[:base] }).to eq(["Card"])
  end
end
