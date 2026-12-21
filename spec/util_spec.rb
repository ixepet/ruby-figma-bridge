# spec/util_spec.rb — Util 下载工具的沙箱路径校验与扩展名推断（不发真实网络）
require "spec_helper"

RSpec.describe RubyFigmaBridge::Util do
  describe ".download_file 路径沙箱" do
    it "拒绝越出目录的文件名（不发请求）" do
      expect {
        described_class.download_file("https://example.com/a.png", "/tmp/figma-util-spec-dir", "../escaped.png")
      }.to raise_error(RuntimeError, /沙箱/)
    end

    it "拒绝解析后越出目录的文件名" do
      expect {
        described_class.download_file("https://example.com/a.png", "/tmp/figma-util-spec-dir", "sub/../../../etc/passwd")
      }.to raise_error(RuntimeError, /沙箱/)
    end

    it "非 http(s) 协议直接报错" do
      expect {
        described_class.download_file("ftp://example.com/a", "/tmp/figma-util-spec-dir", "a.png")
      }.to raise_error(RuntimeError, /http\(s\)/)
    end
  end

  describe ".ext_from_content_type" do
    it "常见类型映射正确" do
      expect(described_class.ext_from_content_type("image/png")).to eq(".png")
      expect(described_class.ext_from_content_type("image/jpeg; charset=binary")).to eq(".jpg")
      expect(described_class.ext_from_content_type("image/svg+xml")).to eq(".svg")
      expect(described_class.ext_from_content_type("application/pdf")).to eq(".pdf")
      expect(described_class.ext_from_content_type(nil)).to eq("")
    end
  end
end
