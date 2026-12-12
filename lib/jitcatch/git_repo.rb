# frozen_string_literal: true
# rbs_inline: enabled

require "open3"
require "fileutils"

module JitCatch
  # Thin git wrapper. Every invocation is an argv array, never a shell.
  # `dir` is the directory the reader works in, which can be a directory
  # inside the repository, as a gem's `ruby/` is in a monorepo. git runs
  # from the repository's top, so every path it prints or takes is from
  # there, the way the diff names them.
  class GitRepo
    attr_reader :dir #: String

    # @rbs @location: [String, String]?
    # @rbs @empty_tree: String?

    #: (String path) -> void
    def initialize(path)
      @dir = File.expand_path(path)
      raise UsageError, "not a directory: #{path}" unless File.directory?(@dir)
    end

    # The path of `dir` from the repository's top, with a trailing slash,
    # as `ruby/`, or "" at the top.
    #: () -> String
    def prefix = locate[1]

    # The top of the repository, as git prints it.
    #: () -> String
    def toplevel = locate[0]

    # `role` names the argument the ref came from, as `BASE`: a command
    # takes two refs, and git's own message names neither.
    #: (String ref, ?String? role) -> String
    def rev(ref, role = nil)
      git("rev-parse", "--verify", "--end-of-options", "#{ref}^{commit}").strip
    rescue GitError => err
      raise GitError, "#{[role, ref].compact.join(" ")} names no commit (#{err.message.sub(" failed:", ":")})"
    end

    # `ROOT^` names nothing in git. Reading it as the empty tree lets a
    # review of the first commit use the same BASE HEAD form as any other.
    #: (String ref) -> String
    def base_rev(ref)
      rev(ref, "BASE")
    rescue GitError => err
      child = ref[/\A(.+?)(?:\^1?|~1?)\z/, 1]
      raise err unless child && root_commit?(child)

      empty_tree
    end

    #: (String sha) -> bool
    def empty_tree?(sha)
      sha == empty_tree
    end

    #: (String base, String head) -> String
    def diff(base, head)
      git(
        "diff", "--unified=0", "--no-color", "--no-ext-diff", "--no-renames",
        "--end-of-options", base, head
      )
    end

    #: (String base, String head) -> String
    def name_status(base, head)
      git("diff", "--name-status", "--no-renames", "--end-of-options", base, head)
    end

    # Oldest first. %(trailers) prints the block git itself parses as trailers,
    # verbatim, so cutting it off the end of %B leaves the message without it.
    #: (String base, String head) -> Array[String]
    def commit_messages(base, head)
      range = empty_tree?(base) ? head : "#{base}..#{head}"
      raw = git("log", "--reverse", "--format=%B%x1f%(trailers)%x1e", "--end-of-options", range)
      raw.split("\x1e").filter_map do |record|
        message, separator, trailers = record.partition("\x1f")
        next if separator.empty?

        message = message.rstrip
        block = trailers.rstrip
        block.empty? ? message : message.delete_suffix(block)
      end
    end

    # The commits only base has, which `diff BASE HEAD` undoes, and the
    # merge base `log BASE..HEAD` starts from. Nil when base is an ancestor.
    #: (String base, String head) -> doc?
    def divergence(base, head)
      return nil if empty_tree?(base)

      _stdout, _stderr, status = capture("merge-base", "--is-ancestor", "--end-of-options", base, head)
      return nil if status.success?

      count = git("rev-list", "--count", "--end-of-options", "#{head}..#{base}").strip.to_i
      fork = capture("merge-base", "--end-of-options", base, head).first.strip
      { "base_only" => count, "merge_base" => fork.empty? ? nil : fork }
    end

    Blob = Data.define(
      :path, #: String
      :oid, #: String
      :size #: Integer
    )

    # A symlink is a blob that holds the path it points at, not Ruby. Its
    # target is listed on its own when the repository holds it.
    SYMLINK_MODE = "120000" #: String

    # The Ruby files and the ERB templates at ref.
    # `-z` leaves a path with a tab, a newline, or a quote unquoted too.
    #: (String ref) -> Array[Blob]
    def source_blobs(ref)
      git("ls-tree", "-r", "-l", "-z", "--end-of-options", ref).split("\0").filter_map { |entry|
        meta, path = entry.split("\t", 2) #: [String, String]
        mode, type, oid, size = meta.split #: [String, String, String, String]
        next unless type == "blob" && mode != SYMLINK_MODE && (path.end_with?(".rb") || Template.template?(path) || SourceIndex.script_path?(path))

        Blob.new(path: path, oid: oid, size: size.to_i)
      }.sort_by(&:path)
    end

    # One `cat-file` reads every blob. A `git show` per file cost one process
    # each, which was most of the time `context` took.
    # Each blob's text, by its oid.
    #: (Array[String] oids) -> Hash[String, String]
    def read_blobs(oids)
      return {} if oids.empty?

      stdout, stderr, status = Open3.capture3(
        "git", "--no-pager", "-C", @dir, "cat-file", "--batch",
        stdin_data: "#{oids.join("\n")}\n", binmode: true
      )
      raise GitError, "git cat-file failed: #{stderr.strip}" unless status.success?

      parse_blobs(stdout, oids.size)
    end

    #: (String ref, String path) -> String?
    def show(ref, path)
      stdout, _stderr, status = capture("show", "--end-of-options", "#{ref}:#{path}")
      status.success? ? stdout : nil
    end

    # The parts of the Ruby files at ref that match pattern, an extended
    # regexp, one per line. git grep exits 1 when nothing matches.
    #: (String ref, String pattern) -> String
    def ruby_matches(ref, pattern)
      stdout, _stderr, status = capture("grep", "-h", "-o", "-I", "-E", "-e", pattern, ref, "--", "*.rb")
      status.success? ? stdout : ""
    end

    #: (String path, String sha) -> String
    def worktree_add(path, sha)
      git("worktree", "add", "--detach", "--quiet", "--end-of-options", path, sha)
    end

    #: (String path) -> void
    def worktree_remove(path)
      return unless File.directory?(path)

      _stdout, _stderr, status = capture("worktree", "remove", "--force", "--end-of-options", path)
      FileUtils.remove_entry(path) if !status.success? && File.directory?(path)
    end

    #: () -> [String, String, Process::Status]
    def worktree_prune
      capture("worktree", "prune")
    end

    #: () -> String
    def worktree_list
      git("worktree", "list", "--porcelain")
    end

    # Its stdout, or a GitError with what it printed.
    #: (*String args) -> String
    def git(*args)
      stdout, stderr, status = capture(*args)
      return stdout if status.success?

      detail = stderr.strip
      detail = stdout.strip if detail.empty?
      raise GitError, "git #{args.first} failed: #{detail}"
    end

    private

    # A missing object is a successful cat-file command with no blob body.
    # Check each byte count and the separator before decoding the body.
    #: (String stdout, Integer count) -> Hash[String, String]
    def parse_blobs(stdout, count)
      blobs = {} #: Hash[String, String]
      offset = 0
      count.times do
        newline = stdout.index("\n", offset) or raise GitError, "git cat-file returned an incomplete header"
        header = stdout.byteslice(offset, newline - offset) or raise GitError, "git cat-file returned an invalid header"
        match = /\A([0-9a-f]+) blob (\d+)\z/.match(header) or raise GitError, "git cat-file did not return a blob: #{header}"
        oid = match[1]
        size = match[2].to_i
        offset = newline + 1
        unless size < stdout.bytesize - offset && stdout.getbyte(offset + size) == 10
          raise GitError, "git cat-file returned an incomplete blob: #{oid}"
        end

        body = stdout.byteslice(offset, size) or raise GitError, "git cat-file returned an invalid blob: #{oid}"
        blobs[oid] = as_utf8(body)
        offset += size + 1
      end
      raise GitError, "git cat-file returned unexpected data" unless offset == stdout.bytesize

      blobs
    end


    # A ref that names no commit is no root, so the caller reports its own ref.
    #: (String ref) -> bool
    def root_commit?(ref)
      git("rev-list", "--parents", "-n", "1", "--end-of-options", "#{ref}^{commit}").split.size == 1
    rescue GitError
      false
    end

    #: () -> String
    def empty_tree
      @empty_tree ||= git("hash-object", "-t", "tree", "--end-of-options", File::NULL).strip
    end

    # git quotes a path with non-ASCII bytes by default, and a quoted path
    # names no file in `show` and matches no hunk path.
    #: (*String args) -> [String, String, Process::Status]
    def capture(*args)
      capture_in(toplevel, *args)
    end

    # From a directory inside the repository, `ls-tree` and `grep` list only
    # that directory, by paths from it, which name no file of the diff.
    #: () -> [String, String]
    def locate
      cached = @location
      return cached if cached

      stdout, stderr, status = capture_in(@dir, "rev-parse", "--show-toplevel", "--show-prefix")
      raise GitError, "git rev-parse failed: #{stderr.strip}" unless status.success?

      top, prefix = stdout.lines.map(&:chomp)
      raise GitError, "git rev-parse returned no repository root" unless top && !top.empty?

      @location = [top, prefix.to_s]
    end

    #: (String dir, *String args) -> [String, String, Process::Status]
    def capture_in(dir, *args)
      command = ["git", "--no-pager", "-c", "core.quotePath=false", "-C", dir, *args]
      stdout, stderr, status = Open3.capture3(*command)
      [as_utf8(stdout), as_utf8(stderr), status]
    end

    # Open3 tags output with the locale's encoding, which is US-ASCII under
    # LANG=C. Paths, sources, and messages in a repository are UTF-8 bytes,
    # and a stray invalid byte must not stop a regexp match.
    #: (String text) -> String
    def as_utf8(text)
      text.force_encoding(Encoding::UTF_8)
      text.valid_encoding? ? text : text.scrub("?")
    end
  end
end
