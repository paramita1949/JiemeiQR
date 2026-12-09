package com.jiemei.hualushui;

import android.app.Notification;
import android.app.PendingIntent;
import android.content.Context;
import android.widget.RemoteViews;
import com.dexterous.flutterlocalnotifications.models.NotificationDetails;

/** One visible checkout button in all notification states; original action receiver/payload retained. */
public final class CheckoutNotificationLayout {
    private CheckoutNotificationLayout() {}

    public static Notification apply(Context context, NotificationDetails details, Notification notification) {
        if (details == null || details.id == null || details.id != 20261120 || notification == null) {
            return notification;
        }
        try {
            if (notification.actions == null || notification.actions.length != 1) return notification;
            PendingIntent checkout = notification.actions[0].actionIntent;
            if (checkout == null) return notification;
            RemoteViews button = new RemoteViews(context.getPackageName(), R.layout.checkout_notification);
            button.setOnClickPendingIntent(R.id.checkout_button, checkout);
            notification.contentView = button;
            notification.bigContentView = button;
            notification.headsUpContentView = button;
            // The custom button already carries the original action; don't repeat a footer action.
            notification.actions = new Notification.Action[0];
            if (notification.extras != null) notification.extras.remove(Notification.EXTRA_TEXT);
        } catch (Throwable error) {
            // Fallback to the original notification rather than breaking its delivery.
            CheckoutDeliveryLog.post(context, details, "compact_layout_failed", error);
        }
        return notification;
    }
}
