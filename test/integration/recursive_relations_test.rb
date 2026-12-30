#The MIT License (MIT)
#
#Copyright (c) 2026 rick barrette
#
#Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
#THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

require File.expand_path('../test_helper', __dir__)

class RecursiveRelationsTest < Redmine::IntegrationTest
  def setup
    log_user('jsmith', 'jsmith')
    @base, @a, @b, @c = Array.new(4) { Issue.generate!(project_id: 1) }
  end

  def relate(*issues, type: 'relates')
    post "/issues/#{@base.id}/relations",
         params: { relation: { issue_to_id: issues.map { |i| "##{i.id}" }.join(', '), relation_type: type } }
    assert_response :redirect
  end

  def related?(one, other)
    IssueRelation.where(issue_from: one, issue_to: other).or(IssueRelation.where(issue_from: other, issue_to: one)).exists?
  end

  def test_issues_related_together_are_related_to_each_other
    assert_difference 'IssueRelation.count', 6 do
      relate(@a, @b, @c)
    end
    assert related?(@a, @b) && related?(@a, @c) && related?(@b, @c)
  end

  def test_one_issue_makes_one_relation
    assert_difference 'IssueRelation.count', 1 do
      relate(@a)
    end
  end

  def test_relations_that_exist_are_left_alone
    IssueRelation.create!(issue_from: @b, issue_to: @a, relation_type: 'blocks')
    assert_difference 'IssueRelation.count', 2 do
      relate(@a, @b)
    end
  end

  def test_only_plain_relations_spread
    assert_difference 'IssueRelation.count', 2 do
      relate(@a, @b, type: 'blocks')
    end
    assert_not related?(@a, @b)
  end

  def test_not_for_more_than_ten_issues
    many = Array.new(11) { Issue.generate!(project_id: 1) }
    assert_difference 'IssueRelation.count', 11 do
      relate(*many)
    end
  end

  def test_needs_permission_on_both_projects
    # jsmith sees the public project 3, but may not relate issues there
    Role.non_member.remove_permission!(:manage_issue_relations)
    other = Issue.generate!(project_id: 3)
    with_settings cross_project_issue_relations: '1' do
      relate(@a, other)
    end
    assert related?(@base, other)
    assert_not related?(@a, other)
  end
end
