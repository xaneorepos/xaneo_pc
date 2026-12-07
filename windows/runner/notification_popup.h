#ifndef RUNNER_NOTIFICATION_POPUP_H_
#define RUNNER_NOTIFICATION_POPUP_H_

#include <flutter/binary_messenger.h>

#include <memory>

class NotificationPopup {
 public:
  explicit NotificationPopup(flutter::BinaryMessenger* messenger);
  ~NotificationPopup();

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

#endif
