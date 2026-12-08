require "octokit"

class GitHub
  def initialize(repository:, milestone:)
    @repository = repository
    @milestone_title = milestone

    @client = Octokit::Client.new(
      access_token: ENV["GITHUB_ACCESS_TOKEN"]
    )
  end

  def exist_milestone?
    !milestone.nil?
  end

  def all_issues_closed?
    milestone[:open_issues] == 0
  end

  def all_issues_labeled?
    milestone_issues.map do |issue|
      issue[:labels].map { |label| label[:name] }
    end.all? do |label_list|
      label_list.include?("accepted") &&
        (label_list.include?("approved") ||
         label_list.include?("confirmed"))
    end
  end

  def missing_tag?
    @client.tags(@repository).none? do |tag|
      tag[:name] == @milestone_title
    end
  end

  def required_checks_pass?
    required = required_status_checks

    # Fail closed if no required checks are configured.
    return false if required.nil? || required.empty?

    # Enable pagination only for check runs.
    previous_auto_paginate = @client.auto_paginate

    begin
      @client.auto_paginate = true

      runs = @client.check_runs_for_ref(
        @repository,
        default_branch
      ).check_runs
    ensure
      @client.auto_paginate = previous_auto_paginate
    end

    # Every required check must exist and have succeeded.
    required.all? do |required_name|
      matching_runs = runs.select do |check|
        check[:name] == required_name
      end

      matching_runs.any? do |check|
        check[:status] == "completed" &&
          check[:conclusion] == "success"
      end
    end
  end

  private

  def milestone
    @milestone ||= @client.milestones(
      @repository,
      state: "all",
      sort: "created",
      direction: "desc"
    ).detect do |milestone|
      milestone[:title] == @milestone_title
    end
  end

  def milestone_issues
    @client.issues(
      @repository,
      milestone: milestone[:number],
      state: "all"
    )
  end

  def required_status_checks
    protection = @client.branch_protection(
      @repository,
      default_branch
    )

    if protection
      protection.dig(:required_status_checks, :contexts) || []
    else
      @client.get(
        "repos/#{@repository}/rules/branches/#{default_branch}"
      ).select do |rule|
        rule[:type] == "required_status_checks"
      end.flat_map do |rule|
        rule.dig(:parameters, :required_status_checks) || []
      end.map do |check|
        check[:context]
      end.compact.uniq
    end
  end

  def default_branch
    @default_branch ||= @client.repository(
      @repository
    )[:default_branch]
  end
end
