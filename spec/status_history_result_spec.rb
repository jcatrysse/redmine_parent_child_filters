# frozen_string_literal: true

require_relative 'spec_helper'

# What the history operators of the status filters answer, written out for:
#
#   top             was the status
#     middle        was the status, in a private journal; in the other project
#       leaf        is the status now
#     plain         was another status
#   single          was the status; no relatives
#   pair_top        in the other project
#     pair_sub      was the status, in a private journal
#
# The administrator reads both private journals, the member only that of pair_sub.
RSpec.describe 'the answer of the status history filters' do
  let(:asked)  { IssueStatus.find(3) }
  let(:issues) { {} }

  before { skip 'this Redmine has no history operators' unless history_operators? }

  def plant_issues
    Setting.cross_project_subtasks = 'system'
    one = Project.find(1)
    other = Project.find(2)
    issues[:top] = create_issue(:project => one)
    issues[:middle] = create_issue(:project => other, :parent => issues[:top])
    issues[:leaf] = create_issue(:project => one, :parent => issues[:middle], :status => asked)
    issues[:plain] = create_issue(:project => one, :parent => issues[:top])
    issues[:single] = create_issue(:project => one)
    issues[:pair_top] = create_issue(:project => other)
    issues[:pair_sub] = create_issue(:project => one, :parent => issues[:pair_top])
    [:top, :single].each { |name| record(name, asked.id, false) }
    [:middle, :pair_sub].each { |name| record(name, asked.id, true) }
    record(:plain, 2, false)
  end

  def record(name, old_status_id, private_notes)
    journal = Journal.create!(:journalized => issues[name], :user => User.find(1), :notes => 'x', :private_notes => private_notes)
    JournalDetail.create!(:journal => journal, :property => 'attr', :prop_key => 'status_id',
                          :old_value => old_status_id.to_s, :value => '1')
  end

  def names_for(filter, operator)
    ids = issue_ids_for(filter => [operator, [asked.id.to_s]])
    issues.select { |_, issue| ids.include?(issue.id) }.keys
  end

  def expect_answers(answers)
    answers.each do |filter, (has_been, changed_from)|
      expect(names_for(filter, 'ev')).to eq(has_been), "#{filter} has been: #{names_for(filter, 'ev')}"
      expect(names_for(filter, '!ev')).to eq(issues.keys - has_been), "#{filter} has never been: #{names_for(filter, '!ev')}"
      expect(names_for(filter, 'cf')).to eq(changed_from), "#{filter} changed from: #{names_for(filter, 'cf')}"
    end
  end

  it 'is right for an administrator' do
    plant_issues

    expect_answers(
      'root_status_id' => [[:top, :middle, :leaf, :plain, :single], [:top, :middle, :leaf, :plain, :single]],
      'parent_status_id' => [[:middle, :leaf, :plain], [:middle, :leaf, :plain]],
      'a_parent_status_id' => [[:middle, :leaf, :plain], [:middle, :leaf, :plain]],
      'child_status_id' => [[:top, :middle, :pair_top], [:top, :pair_top]],
      'a_child_status_id' => [[:top, :middle, :pair_top], [:top, :pair_top]],
      'tree_status_id' => [issues.keys, issues.keys],
      'tree_parent_status_id' => [[:top, :middle, :leaf, :plain, :single], [:top, :middle, :leaf, :plain, :single]],
      'tree_child_status_id' => [issues.keys, issues.keys]
    )
  end

  it 'is right for a member who may read private notes in one of the projects' do
    plant_issues
    Role.find(1).add_permission!(:view_private_notes)
    Role.find(2).remove_permission!(:view_private_notes)
    User.current = User.find(2)

    expect_answers(
      'root_status_id' => [[:top, :middle, :leaf, :plain, :single], [:top, :middle, :leaf, :plain, :single]],
      'parent_status_id' => [[:middle, :plain], [:middle, :plain]],
      'a_parent_status_id' => [[:middle, :leaf, :plain], [:middle, :leaf, :plain]],
      'child_status_id' => [[:middle, :pair_top], [:pair_top]],
      'a_child_status_id' => [[:top, :middle, :pair_top], [:pair_top]],
      'tree_status_id' => [issues.keys, issues.keys],
      'tree_parent_status_id' => [[:top, :middle, :leaf, :plain, :single], [:top, :middle, :leaf, :plain, :single]],
      'tree_child_status_id' => [issues.keys, [:single, :pair_top, :pair_sub]]
    )
  end

  # A lookup per issue is what PostgreSQL expects to be expensive, and then
  # spends a second on compiling, whatever it costs in the end.
  it 'looks the history up as a set of its own' do
    %w[root_status_id parent_status_id a_parent_status_id child_status_id a_child_status_id
       tree_status_id tree_parent_status_id tree_child_status_id].each do |filter|
      sql = unfiltered_query.public_send("sql_for_#{filter}_field", filter, 'ev', [asked.id.to_s])
      looked_up = sql.scan(/journalized_id = (\w+)\.id/).flatten.uniq

      expect(looked_up).to eq(['history']), "#{filter}: #{looked_up}"
    end
  end
end
