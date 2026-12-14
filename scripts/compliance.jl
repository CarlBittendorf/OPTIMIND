include("../src/main.jl")

function script()
    # bearer token, which is valid for five minutes
    token = download_interaction_designer_token(USERNAME, PASSWORD, CLIENT_SECRET)

    # all current participant uuids
    participantuuids = download_interaction_designer_participants(token, STUDY_UUID)

    # calculate cutoff based on day of week
    day = dayname(dayofweek(now()))
    cutoff = day == "Monday" ? Date(now() - Day(3)) : Date(now() - Day(2))

    df = @chain begin
        download_interaction_designer_variable_values(
            token,
            STUDY_UUID,
            participantuuids,
            COMPLIANCE_VARIABLES;
            cutofftime=floor(now(), Day),
            hoursinpast=36 * 24
        )

        unstack([:Participant, :DateTime], :Variable, :Value)

        transform(:DateTime => ByRow(Date) => :Date)

        groupby([:Participant, :Date])
        combine(
            :OverallDayCount => (x -> coalesce(reverse(x)...)) => :Day,
            Cols(endswith("Triggered")) => ((x...) -> count(!ismissing, vcat(x...))) => :Triggered,
            Cols(endswith("Finished")) => ((x...) -> count(!ismissing, vcat(x...))) => :Finished
        )

        # use only participants who are still active
        groupby(:Participant)
        subset(:Date => (x -> maximum(x; init=cutoff) == Date(now()) - Day(1)))

        sort([:Participant, :Date])

        transform(
            :Day => (x -> accumulate((a, b) -> ismissing(b) ? a + 1 : b, x; init=1));
            renamecols=false
        )
        transform(:Day => ByRow(x -> (x <= 3) ? 8 : (4 <= x <= 7) ? 0 : 4) => :Target)

        groupby(:Participant)
        combine(
            [:Day, :Date] => ((days, dates) -> format_days(days[dates .>= cutoff])) => :Days,
            [:Target, :Finished] => ((targets, finishes) -> sum(finishes) / sum(targets)) => :Total,
            [:Target, :Date] => ((targets, dates) -> sum(targets[dates .>= cutoff])) => :Target,
            [:Finished, :Date] => ((finishes, dates) -> sum(finishes[dates .>= cutoff])) => :Finished
        )

        transform([:Target, :Finished] => ByRow((target, finished) -> finished / target) => :Compliance)
        sort([:Compliance, :Total])

        transform([:Compliance, :Total] .=> ByRow(format_compliance); renamecols=false)
        select(:Participant, :Days, :Target, :Finished, :Compliance, :Total)
    end

    if nrow(df) > 0
        send_compliance_email(EMAIL_CREDENTIALS, EMAIL_FEEDBACK_RECEIVERS, df)
    end
end

run_script(script, EMAIL_CREDENTIALS, EMAIL_ERROR_RECEIVER)