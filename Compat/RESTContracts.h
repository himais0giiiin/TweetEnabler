// Generated from analyzed Twitter 7.29.1 request classes. Do not hand edit.
static NSString *TECanonicalRESTPath(NSString *path) {
    return [path hasPrefix:@"/i/api/"] ? [path substringFromIndex:6] : path;
}
static NSDictionary *TERESTContractTable(void) {
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @{
            @"/1.1/account/backup_code.json" : @[ @"GET", @"POST" ],
            @"/1.1/account/cancel_pending_email.json" : @[ @"POST" ],
            @"/1.1/account/create.json" : @[ @"POST" ],
            @"/1.1/account/deactivate.json" : @[ @"POST" ],
            @"/1.1/account/login_verification/remove_method.json" : @[ @"POST" ],
            @"/1.1/account/login_verification/temporary_password.json" : @[ @"POST" ],
            @"/1.1/account/login_verification_enrollment.json" : @[ @"DELETE", @"POST" ],
            @"/1.1/account/login_verification_enrollment_v2.json" : @[ @"GET" ],
            @"/1.1/account/login_verification_request.json" : @[ @"DELETE", @"GET", @"POST" ],
            @"/1.1/account/password_strength.json" : @[ @"POST" ],
            @"/1.1/account/pin_tweet.json" : @[ @"POST" ],
            @"/1.1/account/qr/submit.json" : @[ @"POST" ],
            @"/1.1/account/qr/validate.json" : @[ @"POST" ],
            @"/1.1/account/remove_profile_banner.json" : @[ @"POST" ],
            @"/1.1/account/resend_confirmation_email.json" : @[ @"POST" ],
            @"/1.1/account/settings.json" : @[ @"GET", @"POST" ],
            @"/1.1/account/totp_code.json" : @[ @"GET" ],
            @"/1.1/account/unpin_tweet.json" : @[ @"POST" ],
            @"/1.1/account/update_profile.json" : @[ @"POST" ],
            @"/1.1/account/update_profile_banner.json" : @[ @"POST" ],
            @"/1.1/account/update_profile_image.json" : @[ @"POST" ],
            @"/1.1/account/verify_credentials.json" : @[ @"GET" ],
            @"/1.1/activity/about_me.json" : @[ @"GET" ],
            @"/1.1/activity/about_me/unread.json" : @[ @"GET", @"POST" ],
            @"/1.1/ads/campaigns/account_permissions.json" : @[ @"GET" ],
            @"/1.1/amplify/categories.json" : @[ @"GET" ],
            @"/1.1/amplify/marketplace/defaults.json" : @[ @"GET", @"POST" ],
            @"/1.1/amplify/marketplace/videos.json" : @[ @"GET", @"POST" ],
            @"/1.1/beta/timelines/custom/show.json" : @[ @"GET" ],
            @"/1.1/beta/timelines/timeline.json" : @[ @"GET" ],
            @"/1.1/blocks/create.json" : @[ @"POST" ],
            @"/1.1/blocks/destroy.json" : @[ @"POST" ],
            @"/1.1/blocks/ids.json" : @[ @"GET" ],
            @"/1.1/blocks/list.json" : @[ @"GET" ],
            @"/1.1/bookmark/destroy.json" : @[ @"POST" ],
            @"/1.1/bookmark/entries/add.json" : @[ @"POST" ],
            @"/1.1/bookmark/entries/remove.json" : @[ @"POST" ],
            @"/1.1/bouncer/opt_in.json" : @[ @"POST" ],
            @"/1.1/broadcasts/show.json" : @[ @"GET" ],
            @"/1.1/contacts/destroy.json" : @[ @"POST" ],
            @"/1.1/contacts/destroy/all.json" : @[ @"POST" ],
            @"/1.1/contacts/upload.json" : @[ @"POST" ],
            @"/1.1/contacts/users.json" : @[ @"GET" ],
            @"/1.1/device/install_referrer.json" : @[ @"GET" ],
            @"/1.1/device/register.json" : @[ @"POST" ],
            @"/1.1/device/register_complete.json" : @[ @"POST" ],
            @"/1.1/device/sms_verify_begin.json" : @[ @"POST" ],
            @"/1.1/device/sms_verify_complete.json" : @[ @"POST" ],
            @"/1.1/device/unregister.json" : @[ @"POST" ],
            @"/1.1/direct_messages/report_spam.json" : @[ @"POST" ],
            @"/1.1/dm/conversation.json" : @[ @"GET" ],
            @"/1.1/dm/conversation/mark_read.json" : @[ @"POST" ],
            @"/1.1/dm/conversation/metadata.json" : @[ @"GET" ],
            @"/1.1/dm/destroy.json" : @[ @"POST" ],
            @"/1.1/dm/inbox/components.json" : @[ @"GET" ],
            @"/1.1/dm/new.json" : @[ @"POST" ],
            @"/1.1/dm/permissions.json" : @[ @"GET" ],
            @"/1.1/dm/permissions/secret.json" : @[ @"GET" ],
            @"/1.1/dm/update_last_seen_event_id.json" : @[ @"POST" ],
            @"/1.1/dm/user_updates.json" : @[ @"GET" ],
            @"/1.1/dm/welcome_messages/add_to_conversation.json" : @[ @"POST" ],
            @"/1.1/favorites/create.json" : @[ @"POST" ],
            @"/1.1/favorites/destroy.json" : @[ @"POST" ],
            @"/1.1/followers/list.json" : @[ @"GET" ],
            @"/1.1/followers/vit/list.json" : @[ @"GET" ],
            @"/1.1/foundmedia/search.json" : @[ @"GET" ],
            @"/1.1/friends/following/ids.json" : @[ @"GET" ],
            @"/1.1/friends/following/list.json" : @[ @"GET" ],
            @"/1.1/friends/ids.json" : @[ @"GET" ],
            @"/1.1/friends/list.json" : @[ @"GET" ],
            @"/1.1/friendships/accept.json" : @[ @"POST" ],
            @"/1.1/friendships/cancel.json" : @[ @"POST" ],
            @"/1.1/friendships/create.json" : @[ @"POST" ],
            @"/1.1/friendships/create_all.json" : @[ @"POST" ],
            @"/1.1/friendships/deny.json" : @[ @"POST" ],
            @"/1.1/friendships/destroy.json" : @[ @"POST" ],
            @"/1.1/friendships/destroy_all.json" : @[ @"POST" ],
            @"/1.1/friendships/incoming.json" : @[ @"GET" ],
            @"/1.1/friendships/list.json" : @[ @"GET" ],
            @"/1.1/friendships/outgoing.json" : @[ @"GET" ],
            @"/1.1/friendships/read_all.json" : @[ @"POST" ],
            @"/1.1/friendships/update.json" : @[ @"POST" ],
            @"/1.1/geo/place_page.json" : @[ @"GET" ],
            @"/1.1/geo/places.json" : @[ @"GET" ],
            @"/1.1/guest/activate.json" : @[ @"POST" ],
            @"/1.1/help/settings.json" : @[ @"GET" ],
            @"/1.1/interests/suggestions.json" : @[ @"GET" ],
            @"/1.1/jot/client_event" : @[ @"POST" ],
            @"/1.1/jot/t" : @[ @"POST" ],
            @"/1.1/keyregistry/publish" : @[ @"POST" ],
            @"/1.1/keyregistry/register" : @[ @"POST" ],
            @"/1.1/lists/create.json" : @[ @"POST" ],
            @"/1.1/lists/destroy.json" : @[ @"POST" ],
            @"/1.1/lists/members.json" : @[ @"GET" ],
            @"/1.1/lists/members/create.json" : @[ @"POST" ],
            @"/1.1/lists/members/destroy.json" : @[ @"POST" ],
            @"/1.1/lists/members/show.json" : @[ @"GET" ],
            @"/1.1/lists/memberships.json" : @[ @"GET" ],
            @"/1.1/lists/ownerships.json" : @[ @"GET" ],
            @"/1.1/lists/show.json" : @[ @"GET" ],
            @"/1.1/lists/statuses.json" : @[ @"GET" ],
            @"/1.1/lists/subscribers.json" : @[ @"GET" ],
            @"/1.1/lists/subscribers/create.json" : @[ @"POST" ],
            @"/1.1/lists/subscribers/destroy.json" : @[ @"POST" ],
            @"/1.1/lists/subscriptions.json" : @[ @"GET" ],
            @"/1.1/lists/update.json" : @[ @"POST" ],
            @"/1.1/live_pipeline/events" : @[ @"GET" ],
            @"/1.1/live_pipeline/update_subscriptions" : @[ @"POST" ],
            @"/1.1/media/media_tags/delete.json" : @[ @"POST" ],
            @"/1.1/media/metadata/create.json" : @[ @"POST" ],
            @"/1.1/moments/create.json" : @[ @"POST" ],
            @"/1.1/moments/feedback/add.json" : @[ @"GET" ],
            @"/1.1/moments/get_recommended_tweets.json" : @[ @"GET" ],
            @"/1.1/moments/guide.json" : @[ @"GET" ],
            @"/1.1/moments/like.json" : @[ @"POST" ],
            @"/1.1/moments/list_user_moments.json" : @[ @"GET" ],
            @"/1.1/moments/pivot.json" : @[ @"GET" ],
            @"/1.1/moments/sports/scores.json" : @[ @"GET" ],
            @"/1.1/moments/statuses/update.json" : @[ @"POST" ],
            @"/1.1/moments/subscribe.json" : @[ @"POST" ],
            @"/1.1/moments/unlike.json" : @[ @"POST" ],
            @"/1.1/moments/unsubscribe.json" : @[ @"POST" ],
            @"/1.1/moments/user/metadata/user_moments_badge/clear.json" : @[ @"POST" ],
            @"/1.1/mutes/advanced_filters.json" : @[ @"GET", @"POST" ],
            @"/1.1/mutes/conversations/create.json" : @[ @"POST" ],
            @"/1.1/mutes/conversations/destroy.json" : @[ @"POST" ],
            @"/1.1/mutes/keywords/create.json" : @[ @"POST" ],
            @"/1.1/mutes/keywords/destroy.json" : @[ @"POST" ],
            @"/1.1/mutes/keywords/discouraged.json" : @[ @"GET" ],
            @"/1.1/mutes/keywords/list.json" : @[ @"GET" ],
            @"/1.1/mutes/keywords/update.json" : @[ @"POST" ],
            @"/1.1/mutes/users/create.json" : @[ @"POST" ],
            @"/1.1/mutes/users/destroy.json" : @[ @"POST" ],
            @"/1.1/mutes/users/ids.json" : @[ @"GET" ],
            @"/1.1/mutes/users/list.json" : @[ @"GET" ],
            @"/1.1/notifications/application_state/set_current_user.json" : @[ @"POST" ],
            @"/1.1/notifications/settings/checkin.json" : @[ @"POST" ],
            @"/1.1/notifications/settings/login.json" : @[ @"POST" ],
            @"/1.1/notifications/settings/logout.json" : @[ @"POST" ],
            @"/1.1/notifications/settings/save.json" : @[ @"POST" ],
            @"/1.1/oauth/logout" : @[ @"POST" ],
            @"/1.1/onboarding/task.json" : @[ @"POST" ],
            @"/1.1/people_discovery/modules.json" : @[ @"GET" ],
            @"/1.1/promoted_content/log.json" : @[ @"POST" ],
            @"/1.1/saved_searches/create.json" : @[ @"POST" ],
            @"/1.1/saved_searches/list.json" : @[ @"GET" ],
            @"/1.1/search/typeahead.json" : @[ @"GET" ],
            @"/1.1/signup/sms_verify_begin.json" : @[ @"POST" ],
            @"/1.1/signup/sms_verify_complete.json" : @[ @"POST" ],
            @"/1.1/signup/voice_verify_begin.json" : @[ @"POST" ],
            @"/1.1/signup/voice_verify_complete.json" : @[ @"POST" ],
            @"/1.1/statuses/favorited_by.json" : @[ @"GET" ],
            @"/1.1/statuses/flag_possibly_sensitive.json" : @[ @"DELETE", @"PUT" ],
            @"/1.1/statuses/lookup.json" : @[ @"GET" ],
            @"/1.1/statuses/mentions_timeline.json" : @[ @"GET" ],
            @"/1.1/statuses/report_spam.json" : @[ @"POST" ],
            @"/1.1/statuses/retweeted_by.json" : @[ @"GET" ],
            @"/1.1/statuses/update.json" : @[ @"POST" ],
            @"/1.1/statuses/update_with_media.json" : @[ @"POST" ],
            @"/1.1/statuses/user_timeline.json" : @[ @"GET" ],
            @"/1.1/stickerprovider/catalog.json" : @[ @"GET" ],
            @"/1.1/stickerprovider/invalid_stickers.json" : @[ @"GET" ],
            @"/1.1/stickerprovider/stickers.json" : @[ @"GET" ],
            @"/1.1/storystream/stories.json" : @[ @"GET" ],
            @"/1.1/timeline/home.json" : @[ @"GET" ],
            @"/1.1/timeline/reactive.json" : @[ @"GET" ],
            @"/1.1/timeline/user.json" : @[ @"GET" ],
            @"/1.1/timelines/feedback.json" : @[ @"POST" ],
            @"/1.1/traffic/map.json" : @[ @"GET" ],
            @"/1.1/translations/show.json" : @[ @"GET" ],
            @"/1.1/trends/available.json" : @[ @"GET" ],
            @"/1.1/trends/plus.json" : @[ @"GET" ],
            @"/1.1/users/contributees.json" : @[ @"GET" ],
            @"/1.1/users/contributees/accept.json" : @[ @"POST" ],
            @"/1.1/users/contributees/destroy.json" : @[ @"POST" ],
            @"/1.1/users/contributees/pending.json" : @[ @"GET" ],
            @"/1.1/users/email_phone_info.json" : @[ @"GET" ],
            @"/1.1/users/extended_profile.json" : @[ @"GET" ],
            @"/1.1/users/lookup.json" : @[ @"GET" ],
            @"/1.1/users/phone_number_available.json" : @[ @"GET" ],
            @"/1.1/users/recommendations.json" : @[ @"GET" ],
            @"/1.1/users/report_spam.json" : @[ @"POST" ],
            @"/1.1/users/show.json" : @[ @"GET" ],
            @"/1.1/users/suggestions.json" : @[ @"GET" ],
            @"/1.1/videoads/v2/prerolls.json" : @[ @"POST" ],
        };
    });
    return table;
}
static NSArray *TERESTDynamicContracts(void) {
    static NSArray *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = @[
            @{
                @"path" : @"/1.1/dm/conversation/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/accept.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/accept\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/add_participants.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/add_participants\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/delete.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/delete\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/disable_notifications.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/disable_notifications\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/enable_notifications.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/enable_notifications\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/mark_read.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/mark_read\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/metadata.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/metadata\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/typing.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/typing\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/update_avatar.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/update_avatar\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/update_mention_notifications_setting.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/update_mention_notifications_setting\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/conversation/%@/update_name.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/dm/conversation/[A-Za-z0-9_-]+/update_name\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/dm/inbox_timeline/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/dm/inbox_timeline/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/feedback/dismiss/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/feedback/dismiss/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/feedback/submit/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/feedback/submit/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/keyregistry/extract_prekey_bundle/%@",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/keyregistry/extract_prekey_bundle/[A-Za-z0-9_-]+$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/live_event/1/%@/subscription.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/live_event/1/[A-Za-z0-9_-]+/subscription\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/live_event/1/%@/timeline.json",
                @"regex" :
                    [NSRegularExpression regularExpressionWithPattern:
                                             @"^/1\\.1/live_event/1/[A-Za-z0-9_-]+/timeline\\.json$"
                                                              options:0
                                                                error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/live_video_stream/status/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/live_video_stream/status/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/moments/capsule/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/moments/capsule/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/moments/curate/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/moments/curate/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/moments/curate_metadata/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/moments/curate_metadata/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/moments/delete/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/moments/delete/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/moments/set_cover/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/moments/set_cover/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/moments/update/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/moments/update/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/saved_searches/destroy/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/saved_searches/destroy/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/statuses/destroy/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/statuses/destroy/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/statuses/retweet/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/statuses/retweet/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/statuses/show/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/statuses/show/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/statuses/unretweet/%@.json",
                @"regex" :
                    [NSRegularExpression regularExpressionWithPattern:
                                             @"^/1\\.1/statuses/unretweet/[A-Za-z0-9_-]+\\.json$"
                                                              options:0
                                                                error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/stickerprovider/stickers/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/stickerprovider/stickers/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/strato/column/User/%@/interestSelections",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/strato/column/User/[A-Za-z0-9_-]+/interestSelections$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/strato/column/User/%@/periscope/authConsent",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/strato/column/User/[A-Za-z0-9_-]+/periscope/authConsent$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET", @"POST" ]
            },
            @{
                @"path" : @"/1.1/strato/column/User/%lld/account-security/twoFactorAuthSettings",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/strato/column/User/[0-9]+/account\\-security/twoFactorAuthSettings$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/strato/column/User/%lld/notifications/%@",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/strato/column/User/[0-9]+/notifications/[A-Za-z0-9_-]+$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"POST" ]
            },
            @{
                @"path" : @"/1.1/strato/column/User/%lld/notifications/emailNotifications",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:
                        @"^/1\\.1/strato/column/User/[0-9]+/notifications/emailNotifications$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
            @{
                @"path" : @"/1.1/users/suggestions/%@.json",
                @"regex" : [NSRegularExpression
                    regularExpressionWithPattern:@"^/1\\.1/users/suggestions/[A-Za-z0-9_-]+\\.json$"
                                         options:0
                                           error:NULL],
                @"methods" : @[ @"GET" ]
            },
        ];
    });
    return table;
}
static NSString *TERESTContractPath(NSString *input, NSString *method) {
    NSString *path = TECanonicalRESTPath(input);
    if (!path.length || !method.length) return nil;
    if ([TERESTContractTable()[path] containsObject:method.uppercaseString]) return path;
    for (NSDictionary *entry in TERESTDynamicContracts()) {
        NSRegularExpression *regex = entry[@"regex"];
        if ([entry[@"methods"] containsObject:method.uppercaseString] &&
            [regex numberOfMatchesInString:path options:0 range:NSMakeRange(0, path.length)])
            return entry[@"path"];
    }
    return nil;
}
static BOOL TEUseWebRESTContract(NSString *path, NSString *method) {
    path = TECanonicalRESTPath(path);
    if ([path hasPrefix:@"/1.1/media/"]) return NO;
    if ([path hasPrefix:@"/1.1/dm/"]) return NO;
    if ([path hasPrefix:@"/1.1/notifications/"]) return NO;
    if ([path hasPrefix:@"/1.1/jot/"]) return NO;
    if ([path hasPrefix:@"/1.1/onboarding/"]) return NO;
    if ([path hasPrefix:@"/1.1/oauth/"]) return NO;
    if ([path hasPrefix:@"/1.1/keyregistry/"]) return NO;
    if ([path hasPrefix:@"/1.1/live_pipeline/"]) return NO;
    if ([@[
            @"/1.1/account/update_profile_image.json", @"/1.1/account/update_profile_banner.json",
            @"/1.1/friendships/incoming.json", @"/1.1/friendships/list.json",
            @"/1.1/mutes/users/ids.json", @"/1.1/users/email_phone_info.json",
            @"/1.1/users/recommendations.json", @"/1.1/search/typeahead.json"
        ] containsObject:path])
        return NO;
    return TERESTContractPath(path, method) != nil;
}
static NSString *TESafeRESTContractEndpoint(NSURLRequest *r) {
    NSString *path = TERESTContractPath(r.URL.path, r.HTTPMethod ?: @"GET");
    return path ? [[path stringByReplacingOccurrencesOfString:@"%@" withString:@":segment"]
                      stringByReplacingOccurrencesOfString:@"%lld"
                                                withString:@":segment"]
                : nil;
}
