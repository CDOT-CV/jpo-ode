package us.dot.its.jpo.ode.kafka.listeners;

import java.nio.charset.StandardCharsets;
import lombok.extern.slf4j.Slf4j;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Component;

/**
 * Publishes records that could not be processed to the dead letter topic for their source topic,
 * with headers describing where the record came from and why it failed.
 */
@Slf4j
@Component
public class DeadLetterPublisher {

  private final KafkaTemplate<String, String> kafkaTemplate;

  public DeadLetterPublisher(KafkaTemplate<String, String> kafkaTemplate) {
    this.kafkaTemplate = kafkaTemplate;
  }

  /**
   * Sends the failed record's original key and value to its dead letter topic.
   *
   * @param failedRecord the record that failed processing
   * @param e            the exception that caused the failure
   */
  public void publish(ConsumerRecord<String, String> failedRecord, Exception e) {
    String dlqTopic = dlqName(failedRecord.topic());

    ProducerRecord<String, String> deadLetter =
        new ProducerRecord<>(dlqTopic, null, failedRecord.key(), failedRecord.value(), failedRecord.headers());
    deadLetter.headers()
        .add("source-topic", bytes(failedRecord.topic()))
        .add("source-partition", bytes(Integer.toString(failedRecord.partition())))
        .add("source-offset", bytes(Long.toString(failedRecord.offset())))
        .add("source-timestamp", bytes(Long.toString(failedRecord.timestamp())))
        .add("failure-type", bytes(e.getClass().getName()))
        .add("failure-message",
            bytes(String.valueOf(NestedExceptionUtils.getMostSpecificCause(e).getMessage())));

    kafkaTemplate.send(deadLetter).whenComplete((result, ex) -> {
      if (ex != null) {
        log.error("Failed to publish record from {} to dead letter topic {}",
            failedRecord.topic(), dlqTopic, ex);
      }
    });
  }

  /**
   * Returns the dead letter topic name for a source topic, matching the names provisioned by
   * Jikkou.
   */
  public static String dlqName(String originalTopic) {
    String prefix = "topic.";
    String topicName =
        originalTopic.startsWith(prefix) ? originalTopic.substring(prefix.length()) : originalTopic;
    return "dlq." + topicName;
  }

  private static byte[] bytes(String value) {
    return value.getBytes(StandardCharsets.UTF_8);
  }
}
