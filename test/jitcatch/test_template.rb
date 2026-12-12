# frozen_string_literal: true

require_relative "../test_helper"

class TestTemplate < Minitest::Test
  def test_leading_adjacent_and_multibyte_tags_keep_their_line_numbers
    assert_equal "", JitCatch::Template.as_ruby("plain text <%= unfinished")
    assert_equal "__erb_out__ x;__erb_out__ y;", JitCatch::Template.as_ruby("<%= x %><%= y %>")
    source = "字\n<%# a\nb %>☃\n<%= item %>\n<%- save -%>"
    assert_equal "\n\n\n__erb_out__ item;\n save ;", JitCatch::Template.as_ruby(source)
  end
end
