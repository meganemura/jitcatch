# frozen_string_literal: true

require_relative "../test_helper"

class TestGitRepo < Minitest::Test
  def test_root_prefix_and_the_parent_of_the_first_commit
    repo = Support::Repo.new
    repo.write("sub/file.rb", "x")
    first = repo.commit("first", date: "2025-01-01T00:00:00Z")
    root = JitCatch::GitRepo.new(repo.dir)
    nested = JitCatch::GitRepo.new(File.join(repo.dir, "sub"))

    assert_equal "", root.prefix
    assert_equal File.realpath(repo.dir), root.toplevel
    assert_equal root.toplevel, nested.toplevel
    assert_equal "sub/", nested.prefix
    assert_equal first, nested.base_rev("HEAD")
    assert nested.empty_tree?(nested.base_rev("HEAD^"))
    assert_raises(JitCatch::GitError) { nested.base_rev("not-a-commit^") }
  ensure
    repo&.destroy
  end

  def test_a_missing_blob_is_not_an_empty_blob
    repo = Support::Repo.new
    git = JitCatch::GitRepo.new(repo.dir)
    empty = git.git("hash-object", "-w", "--stdin").strip
    assert_equal({ empty => "" }, git.read_blobs([empty]))
    assert_raises(JitCatch::GitError) { git.read_blobs([empty, "0" * empty.size]) }
  ensure
    repo&.destroy
  end

  def test_an_incomplete_batch_is_not_returned_as_a_partial_blob
    git = JitCatch::GitRepo.new(__dir__)
    oid = "a" * 40
    header = "#{oid} blob 3\n"
    ["", "#{oid} blob 3", "#{oid} blob bad\naaa\n", header, header + "a\n", header + "abc", header + "abc!"].each do |batch|
      assert_raises(JitCatch::GitError, batch) { git.send(:parse_blobs, batch.b, 1) }
    end
    assert_equal({ oid => "字" }, git.send(:parse_blobs, (header + "字\n").b, 1))
    assert_raises(JitCatch::GitError) { git.send(:parse_blobs, (header + "字\n").b, 2) }
  end
end
