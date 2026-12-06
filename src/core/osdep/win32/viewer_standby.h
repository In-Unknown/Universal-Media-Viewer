/* SPDX-License-Identifier: LGPL-2.1-or-later */
#pragma once
struct viewer_standby;
struct viewer_standby *viewer_standby_parse(void *parent, const char *args);
char *viewer_wait_for_open(struct viewer_standby *standby);
