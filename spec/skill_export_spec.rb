# spec/skill_export_spec.rb — Skill 导出测试
require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe RubyFigmaBridge::SkillExport do
  before(:each) do
    @tmpdir = Dir.mktmpdir
  end

  after(:each) do
    FileUtils.remove_entry(@tmpdir)
  end

  describe ".source_dir" do
    it "points to skills/ruby-figma-bridge" do
      expect(described_class.source_dir).to include("skills/ruby-figma-bridge")
      expect(File.directory?(described_class.source_dir)).to be_truthy
    end
  end

  describe ".export" do
    it "exports skill files to target directory" do
      dest = File.join(@tmpdir, "my-skill")
      success, message, files = described_class.export(to: dest)

      expect(success).to be_truthy
      expect(message).to include(dest)
      expect(files).to include("SKILL.md")
      expect(files).to include("references/sop.md")
      expect(files).to include("references/fidelity-checklist.md")
      expect(files).to include("references/layer-organization.md")
      expect(files).to include("references/troubleshooting.md")
      expect(File.exist?(File.join(dest, "SKILL.md"))).to be_truthy
    end

    it "refuses to overwrite without force" do
      dest = File.join(@tmpdir, "my-skill")
      described_class.export(to: dest)

      success, message, _files = described_class.export(to: dest, force: false)
      expect(success).to be_falsey
      expect(message).to include("已存在")
      expect(message).to include("--force")
    end

    it "overwrites with force" do
      dest = File.join(@tmpdir, "my-skill")
      described_class.export(to: dest)

      success, _message, _files = described_class.export(to: dest, force: true)
      expect(success).to be_truthy
    end

    it "creates parent directories as needed" do
      dest = File.join(@tmpdir, "deep", "nested", "skill")
      success, _message, _files = described_class.export(to: dest)
      expect(success).to be_truthy
      expect(File.exist?(File.join(dest, "SKILL.md"))).to be_truthy
    end

    it "expands ~ in target path" do
      dest = "~/test-skill-export-#{SecureRandom.hex(4)}"
      begin
        success, _message, _files = described_class.export(to: dest)
        expect(success).to be_truthy
        expanded = File.expand_path(dest)
        expect(File.exist?(File.join(expanded, "SKILL.md"))).to be_truthy
      ensure
        FileUtils.rm_rf(File.expand_path(dest))
      end
    end
  end
end
