# frozen_string_literal: true

require_relative 'spec_helper'

# redmine_issue_field_visibility hides a field per role, so a user can see the
# assignee in one project and not in the next. A query over both still offers
# the assignee filter, and the people filters then have to leave the field alone
# in the project that hides it. Where that plugin is installed these examples run
# against it; elsewhere a stand-in answers with the condition it would return.
RSpec.describe 'people filters and fields hidden in some projects only' do
  let(:hiding)  { Project.find(1) }
  let(:showing) { Project.find(2) }
  let(:other)   { User.find(3) }
  let(:viewer) do
    user = User.new(:firstname => 'Per', :lastname => 'Project', :mail => 'per.project@example.net')
    user.login = 'perproject'
    user.save!
    { hiding => hiding_role, showing => role('PCF showing') }.each do |project, role|
      Member.create!(:project => project, :principal => user, :roles => [role])
    end
    user.reload
  end
  let(:hiding_role) { role('PCF hiding') }

  let!(:assigned)  { both(:assigned_to_id => other.id) }
  let!(:authored)  { both(:author_id => other.id) }
  let!(:mentioned) { both(:description => "cc @#{other.login}") }

  before { User.current = viewer }

  def field_visibility?
    Redmine::Plugin.installed?(:redmine_issue_field_visibility)
  end

  def role(name)
    role = Role.new(:name => name, :issues_visibility => 'all')
    role.permissions = role.setable_permissions.map(&:name)
    role.save!
    role
  end

  # The same issue in the hiding and in the showing project.
  def both(attributes)
    [hiding, showing].map do |project|
      issue = create_issue(:project => project)
      issue.update_columns({ :assigned_to_id => nil }.merge(attributes))
      issue.id
    end
  end

  def hide(field)
    if field_visibility?
      Setting.plugin_redmine_issue_field_visibility = { 'hiddenfields' => { hiding_role.id.to_s => { field => '1' } } }
    else
      project_id = hiding.id
      stub_const('RedmineIssueFieldVisibility', Module.new do
        define_singleton_method(:limit_filter) do |sql, operator, name|
          raise ArgumentError, "unexpected operator #{operator}" unless operator == '='

          name == field ? "((#{Issue.table_name}.project_id NOT IN (#{project_id})) AND (#{sql}))" : sql
        end
      end)
    end
  end

  def ids(field, operator)
    issue_ids_for(field => [operator, [other.id.to_s]]) & (assigned + authored + mentioned)
  end

  it 'uses the assignee in every project while none hides it' do
    expect(ids('involved_id', '=')).to match_array(assigned + authored)
    expect(ids('involved_id', '!')).to match_array(mentioned)
  end

  %w[involved_id involved_or_mentioned_id].each do |filter|
    it "#{filter} leaves the assignee out in the project that hides it" do
      hide('assigned_to_id')

      expect(ids(filter, '=') & (assigned + authored)).to match_array([assigned.last] + authored)
    end

    it "#{filter} does not reveal the assignee through \"is not\" either" do
      hide('assigned_to_id')

      expect(ids(filter, '!') & (assigned + authored)).to eq([assigned.first])
    end
  end

  %w[mentioned_id involved_or_mentioned_id].each do |filter|
    it "#{filter} does not search the description in the project that hides it" do
      hide('description')

      expect(ids(filter, '=') & mentioned).to eq([mentioned.last])
      expect(ids(filter, '!') & mentioned).to eq([mentioned.first])
    end
  end

  # Only where the plugin itself is not installed: it needs its own constant.
  unless Redmine::Plugin.installed?(:redmine_issue_field_visibility)
    it 'does not change the filters for a version of the other plugin without the decision per project' do
      stub_const('RedmineIssueFieldVisibility', Module.new)

      expect(ids('involved_id', '=')).to match_array(assigned + authored)
    end
  end
end
