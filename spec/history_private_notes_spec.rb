# frozen_string_literal: true

require_relative 'spec_helper'

# Redmine's history operators skip a private journal unless the user may read
# private notes in the project of the issue. The status filters ask them about a
# relative, which can live in another project than the issue in the list: the
# permission that counts is the one in the project of the relative.
RSpec.describe 'status history of a relative in another project' do
  let(:listed_in)   { Project.find(1) }
  let(:relative_in) { Project.find(2) }
  let(:old_status)  { IssueStatus.find(3) }
  let(:viewer) do
    user = User.new(:firstname => 'Private', :lastname => 'Notes', :mail => 'private.notes@example.net')
    user.login = 'pcfnotes'
    user.save!
    [listed_in, relative_in].each { |project| Member.create!(:project => project, :principal => user, :roles => [roles[project]]) }
    user.reload
  end
  let(:roles) do
    [listed_in, relative_in].to_h do |project|
      role = Role.new(:name => "PCF notes #{project.id}", :issues_visibility => 'all')
      role.permissions = role.setable_permissions.map(&:name)
      role.save!
      [project, role]
    end
  end

  # Whose relative above it, or below it, has the private journal.
  let!(:under) { listed_with_relative(:parent) }
  let!(:above) { listed_with_relative(:child) }

  before do
    skip 'this Redmine has no history operators' unless history_operators?
    User.current = viewer
  end

  def listed_with_relative(kind)
    Setting.cross_project_subtasks = 'system'
    top = create_issue(:project => kind == :parent ? relative_in : listed_in)
    bottom = create_issue(:project => kind == :parent ? listed_in : relative_in, :parent => top)
    listed, relative = kind == :parent ? [bottom, top] : [top, bottom]
    journal = Journal.create!(:journalized => relative, :user => User.find(1), :notes => 'secret', :private_notes => true)
    JournalDetail.create!(:journal => journal, :property => 'attr', :prop_key => 'status_id',
                          :old_value => old_status.id.to_s, :value => relative.status_id.to_s)
    listed
  end

  def ids(filter, operator)
    issue_ids_for(filter => [operator, [old_status.id.to_s]])
  end

  { 'root_status_id' => :under, 'parent_status_id' => :under, 'a_parent_status_id' => :under,
    'child_status_id' => :above, 'a_child_status_id' => :above, 'tree_status_id' => :under,
    'tree_parent_status_id' => :under, 'tree_child_status_id' => :above }.each do |filter, listed|
    context filter do
      let(:issue) { public_send(listed) }

      it 'does not answer from a private journal the user may not read in its project' do
        roles[relative_in].remove_permission!(:view_private_notes)

        expect(ids(filter, 'ev')).not_to include(issue.id)
        expect(ids(filter, 'cf')).not_to include(issue.id)
        expect(ids(filter, '!ev')).to include(issue.id)
      end

      it 'answers from a private journal the user may read in its project only' do
        roles[listed_in].remove_permission!(:view_private_notes)

        expect(ids(filter, 'ev')).to include(issue.id)
        expect(ids(filter, 'cf')).to include(issue.id)
        expect(ids(filter, '!ev')).not_to include(issue.id)
      end
    end
  end

  # A reference to the project of the listed issue makes the database run the
  # subquery again for every issue, which does not finish on a large installation.
  %w[tree_status_id tree_parent_status_id tree_child_status_id].each do |filter|
    it "#{filter} looks for the trees once, not once per issue" do
      sql = unfiltered_query.public_send("sql_for_#{filter}_field", filter, 'ev', [old_status.id.to_s])

      expect(sql).not_to match(/\bprojects\./)
    end
  end

  # MySQL is the one that says so in its plan; the others never did this.
  %w[tree_parent_status_id tree_parent_tracker_id tree_child_status_id tree_child_tracker_id].each do |filter|
    it "#{filter} is not run again for every issue when it is negated" do
      query = unfiltered_query
      query.add_filter(filter, '!', ['1'])
      plan = Issue.connection.select_all("EXPLAIN #{query.base_scope.to_sql}").to_a

      expect(plan).not_to be_empty
      expect(plan.to_s).not_to include('DEPENDENT UNION')
    end
  end
end
