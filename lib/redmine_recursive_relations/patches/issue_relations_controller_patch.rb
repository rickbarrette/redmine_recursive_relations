#The MIT License (MIT)
#
#Copyright (c) 2026 rick barrette
#
#Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
#
#The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
#
#THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

module RedmineRecursiveRelations
  module Patches
    # When several issues are related to an issue at once ("12, #13, 15"), also relates those issues to
    # each other. Only for symmetric relation types (see CROSS_LINK_TYPES): cross-linking "blocks",
    # "precedes" or "duplicates" would invent relations nobody asked for, and "precedes" reschedules
    # dates and "duplicates" closes issues.
    module IssueRelationsControllerPatch
      extend ActiveSupport::Concern

      # Relation types that are cross-linked. "relates" is the only symmetric type in core Redmine.
      CROSS_LINK_TYPES = %w[relates].freeze

      # Most issues cross-linked from one request: n issues make n*(n-1)/2 relations, each with a
      # history entry on both issues (10 issues -> 45 relations)
      MAX_CROSS_LINKED_ISSUES = 10

      included do
        # Redmine's create overwrites params[:relation][:issue_to_id] while looping, so keep the original
        before_action :store_original_relation_params, only: [:create]
        after_action :create_cross_relations, only: [:create]
      end

      private

      def log(msg)
        Rails.logger.info "[RedmineRecursiveRelations] #{msg}"
      end

      def store_original_relation_params
        relation = params[:relation]
        return unless relation.respond_to?(:[])

        @original_issue_to_ids = relation[:issue_to_id].dup
        @original_relation_type = relation[:relation_type].presence || IssueRelation::TYPE_RELATES
      end

      def create_cross_relations
        return unless @issue && @original_issue_to_ids
        return unless CROSS_LINK_TYPES.include?(@original_relation_type)

        requested_ids = parse_issue_ids(@original_issue_to_ids)
        return if requested_ids.size < 2

        # Only issues Redmine actually related to the base issue (works the same for the form,
        # a plain form post and the API)
        targets = Issue.visible.where(id: related_to_base(requested_ids)).order(:id).to_a
        return if targets.size < 2

        if targets.size > MAX_CROSS_LINKED_ISSUES
          log "Not cross-linking #{targets.size} issues from ##{@issue.id}: more than #{MAX_CROSS_LINKED_ISSUES}"
          return
        end

        cross_link(targets)
      rescue StandardError => e
        # The requested relations are already saved; don't turn this into an error page
        log "Cross-linking from ##{@issue&.id} failed: #{e.class}: #{e.message}"
      end

      # Accepts what Redmine accepts: "12, #13, 15", an array of ids, or a single integer
      def parse_issue_ids(value)
        Array(value.is_a?(String) ? value.split(',') : value)
          .map { |v| v.to_s.strip[/\A#?(\d+)\z/, 1] }
          .compact.map(&:to_i).uniq
      end

      def related_to_base(ids)
        IssueRelation.where(issue_from_id: @issue.id, issue_to_id: ids).pluck(:issue_to_id) +
          IssueRelation.where(issue_to_id: @issue.id, issue_from_id: ids).pluck(:issue_from_id)
      end

      def cross_link(issues)
        ids = issues.map(&:id)
        already_related = IssueRelation.where(issue_from_id: ids, issue_to_id: ids)
                                       .pluck(:issue_from_id, :issue_to_id).map(&:minmax).to_set

        issues.combination(2).each do |issue_from, issue_to|
          next if already_related.include?([issue_from.id, issue_to.id].minmax)

          # Neither issue is the one the user is editing, so they need permission on both projects
          unless [issue_from, issue_to].all? { |i| User.current.allowed_to?(:manage_issue_relations, i.project) }
            log "Skipping ##{issue_from.id} - ##{issue_to.id}: no permission to manage relations there"
            next
          end

          relation = IssueRelation.new(relation_type: @original_relation_type)
          relation.issue_from = issue_from
          relation.issue_to = issue_to
          relation.init_journals(User.current)

          begin
            next if relation.save

            log "Could not relate ##{issue_from.id} - ##{issue_to.id}: #{relation.errors.full_messages.join(', ')}"
          rescue ActiveRecord::RecordNotUnique
            # Created at the same moment by someone else
          end
        end
      end
    end
  end
end
